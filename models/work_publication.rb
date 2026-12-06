# frozen_string_literal: true
require 'fileutils'
require 'securerandom'
require_relative '../lib/work_content'

class WorkVersion < Sequel::Model(:work_versions)
end

class WorkGrant < Sequel::Model(:work_grants)
end

# One owner for work storage, audience checks, and publication transitions.
module WorkPublication
  VISIBILITIES = {'private' => '仅自己', 'specified' => '指定用户', 'internal' => '登录用户', 'public' => '公开访问'}.freeze
  ROOT = File.expand_path(ENV['RACK_ENV'] == 'test' ? 'storage/works_test' : 'storage/works')
  class Error < StandardError; end
  module_function

  def root(work)
    raise Error, '作品名称无效' unless Site.valid_username?(work.username)
    File.join(ROOT, work.username)
  end

  def draft(work)
    File.join(root(work), 'draft')
  end

  def lock(work)
    locks = Thread.current[:work_publication_locks] ||= {}
    return yield if locks[root(work)]
    FileUtils.mkdir_p(root(work))
    File.open(File.join(root(work), '.lock'), File::RDWR | File::CREAT, 0600) do |file|
      file.flock(File::LOCK_EX)
      locks[root(work)] = true
      yield
    ensure
      locks.delete(root(work))
      file.flock(File::LOCK_UN)
    end
  end

  def tags(work)
    JSON.parse(work.work_tags)
  end

  def owned?(work, viewer)
    viewer && viewer.owner && work.parent_site_id == viewer.owner.id
  end

  def active?(site)
    site && !site.is_deleted && !site.is_banned
  end

  def readable?(work, viewer)
    return false unless active?(work) && active?(work.owner)
    return true if owned?(work, viewer)
    return true if work.work_visibility == 'public'
    return false unless active?(viewer) && active?(viewer.owner)
    return true if work.work_visibility == 'internal'
    work.work_visibility == 'specified' && WorkGrant.where(site_id: work.id, viewer_id: viewer.owner.id).count > 0
  end

  def visible_dataset(viewer)
    active_owners = Site.where(is_deleted: false, is_banned: false).select(:id)
    ds = Site.where(is_work: true, is_published: true, is_deleted: false, is_banned: false,
                    parent_site_id: active_owners).exclude(published_work_version_id: nil)
    audience = Sequel.expr(work_visibility: 'public')
    if active?(viewer) && active?(viewer.owner)
      audience |= Sequel.expr(work_visibility: 'internal')
      audience |= Sequel.expr(parent_site_id: viewer.owner.id)
      granted = WorkGrant.where(viewer_id: viewer.owner.id).select(:site_id)
      audience |= Sequel.expr(work_visibility: 'specified', id: granted)
    end
    ds.where(audience)
  end

  # Sandboxed documents have an opaque origin: Lax application cookies are not
  # sent for their assets. A separate HttpOnly, path-scoped, short-lived cookie
  # authorizes only this work, never platform management or another work.
  def access_cookie(work, viewer, mode)
    data = {work: work.id, viewer: viewer.id, session: viewer.session_version,
            mode: mode, version: work.published_work_version_id, expires: Time.now.to_i + 600}
    payload = Base64.urlsafe_encode64(JSON.generate(data), padding: false)
    signature = OpenSSL::HMAC.hexdigest('SHA256', Base64.strict_decode64($config['session_secret']), payload)
    "#{payload}.#{signature}"
  end

  def cookie_viewer(work, value, mode)
    payload, signature = value.to_s.split('.', 2)
    return nil unless payload && signature
    expected = OpenSSL::HMAC.hexdigest('SHA256', Base64.strict_decode64($config['session_secret']), payload)
    return nil unless Rack::Utils.secure_compare(expected, signature)
    data = JSON.parse(Base64.urlsafe_decode64(payload))
    return nil unless data['work'] == work.id && data['mode'] == mode && data['expires'].to_i > Time.now.to_i
    return nil if mode == 'published' && data['version'] != work.published_work_version_id
    viewer = Site[id: data['viewer']]
    return nil unless active?(viewer) && active?(viewer.owner) && data['session'] == viewer.session_version
    allowed = mode == 'draft' ? owned?(work, viewer) : readable?(work, viewer)
    allowed ? viewer : nil
  rescue JSON::ParserError, ArgumentError
    nil
  end

  def metadata(work, params)
    attributes = metadata_attributes(params)
    work.update(attributes) unless attributes.empty?
  end

  def metadata_attributes(params)
    attributes = {}
    if params.key?('title') || params.key?(:title)
      title = params[:title].to_s.strip
      raise Error, '标题需要 1–100 个字符' unless title.length.between?(1, 100)
      attributes[:title] = title
    end
    if params.key?('description') || params.key?(:description)
      description = params[:description].to_s.strip
      raise Error, '简介不能超过 500 个字符' if description.length > 500
      attributes[:work_description] = description
    end
    if params.key?('tags') || params.key?(:tags)
      list = params[:tags].to_s.split(/[,，]/).map(&:strip).reject(&:empty?).uniq
      raise Error, '最多 8 个标签，每个不超过 24 个字符' if list.length > 8 || list.any? { |tag| tag.length > 24 }
      attributes[:work_tags] = JSON.generate(list)
    end
    if params.key?('visibility') || params.key?(:visibility)
      raise Error, '无效的可见范围' unless VISIBILITIES.key?(params[:visibility])
      attributes[:work_visibility] = params[:visibility]
    end
    if params.key?('source_download') || params.key?(:source_download)
      attributes[:work_source_download] = %w[1 true on].include?(params[:source_download].to_s)
    end
    attributes
  end

  def create(owner, slug, title)
    slug = slug.to_s.strip.downcase
    raise Error, '作品名称只能包含字母、数字和连字符' unless Site.valid_username?(slug)
    raise Error, '作品名称已被使用' if Site[username: slug]
    raise Error, '已达到账号作品数量上限' if owner.account_sites_dataset.count >= Site::CHILD_SITES_MAX
    raise Error, '标题需要 1–100 个字符' unless title.to_s.strip.length.between?(1, 100)
    Site.create(parent_site_id: owner.id, username: slug, is_work: true, is_published: false,
                work_visibility: 'private', title: title.strip)
  rescue Sequel::UniqueConstraintViolation
    raise Error, '作品名称已被使用'
  end

  # Resolve once using realpath, rejecting traversal and symlinks at every level.
  def file(root_path, requested_path)
    path = requested_path.to_s.sub(%r{\A/+}, '')
    path = 'index.html' if path.empty?
    raise Error, '无效的文件路径' if path.include?('\\') || path.each_codepoint.any? { |c| c < 32 } ||
                                      path.split('/').any? { |part| part == '..' }
    candidate = File.join(root_path, path)
    candidate = File.join(candidate, 'index.html') if File.directory?(candidate)
    return nil unless File.file?(candidate)
    relative = candidate.delete_prefix(root_path + '/')
    cursor = root_path
    relative.split('/').each do |part|
      cursor = File.join(cursor, part)
      raise Error, '不允许符号链接' if File.symlink?(cursor)
    end
    real_root = File.realpath(root_path)
    real_file = File.realpath(candidate)
    raise Error, '文件路径越界' unless real_file.start_with?(real_root + '/')
    real_file
  rescue Errno::ENOENT
    nil
  end

  def files(work)
    paths = Dir.glob(File.join(draft(work), '**', '*'), File::FNM_DOTMATCH)
    raise Error, '不允许符号链接' if paths.any? { |path| File.symlink?(path) }
    paths.reject { |path| %w[. ..].include?(File.basename(path)) || File.directory?(path) }
         .map { |path| path.delete_prefix(draft(work) + '/') }.sort
  end

  def publish(work, note='', attributes: {}, expected_version: nil, file_paths: nil, expected_digest: nil)
    lock(work) do
      work.refresh
      if expected_version && version(work)&.number.to_i != expected_version
        raise Error, '发布版本已改变，请先检查线上版本；本次未发布'
      end
      raise Error, '发布需要根目录 index.html' unless file(draft(work), 'index.html')
      paths = file_paths || files(work)
      if file_paths
        raise Error, '发布文件清单无效' unless paths.is_a?(Array) && paths.length.between?(1, 15_000) &&
          paths.all? { |path| path.is_a?(String) && !path.start_with?('/') && !work.invalid_path?(path) } &&
          paths.uniq.length == paths.length && paths.include?('index.html')
      end
      paths.each { |path| raise Error, '无效的作品文件' unless file(draft(work), path) }
      size = paths.sum { |path| File.size(File.join(draft(work), path)) }
      retained_size = WorkVersion.where(site_id: work.id).sum(:size).to_i
      raise Error, '发布版本已超过作品存储配额' if retained_size + size > work.maximum_space
      storage_key = SecureRandom.hex(16)
      destination = File.join(root(work), 'versions', storage_key)
      FileUtils.mkdir_p(destination)
      committed = false
      begin
        paths.each do |path|
          output = File.join(destination, path)
          FileUtils.mkdir_p(File.dirname(output))
          FileUtils.cp(file(draft(work), path), output)
        end
        if expected_digest
          actual_digest = WorkContent.digest(paths.map { |path| [path, Digest::SHA256.file(File.join(destination, path)).hexdigest] })
          raise Error, '草稿内容已改变，本次未发布，请重新检查文件' unless actual_digest == expected_digest
        end
        DB.transaction do
          number = WorkVersion.where(site_id: work.id).max(:number).to_i + 1
          version = WorkVersion.create(site_id: work.id, number: number, storage_key: storage_key,
                                       note: note.to_s[0, 500], size: size, created_at: Time.now)
          work.update(attributes.merge(published_work_version_id: version.id, is_published: true, published_at: Time.now))
        end
        committed = true
      ensure
        FileUtils.remove_entry(destination) unless committed
      end
    end
    work
  end

  def version(work)
    WorkVersion[site_id: work.id, id: work.published_work_version_id]
  end

  def version_root(work, version_record=version(work))
    return nil unless version_record && version_record.site_id == work.id
    File.join(root(work), 'versions', version_record.storage_key)
  end

  def unpublish(work)
    lock(work) { work.update(is_published: false, published_at: nil) }
  end

  def rollback(work, number)
    lock(work) do
      previous = WorkVersion[site_id: work.id, number: number.to_i]
      raise Error, '找不到可恢复的版本' unless previous && file(version_root(work, previous), 'index.html')
      work.update(published_work_version_id: previous.id, is_published: true, published_at: Time.now)
    end
  end

  # Preserve existing work files while removing the old public storage path.
  def migrate_legacy!
    Site.where(is_work: true).each do |work|
      legacy_root = work.is_deleted ? Site::DELETED_SITES_ROOT : Site::SITE_FILES_ROOT
      legacy = File.join(legacy_root, Site.sharding_dir(work.username), work.username)
      destination = work.is_deleted ? work.deleted_files_path : draft(work)
      if File.directory?(legacy)
        lock(work) do
          raise Error, '旧作品目录与私有存储冲突，请先备份检查' if File.exist?(destination)
          FileUtils.mv(legacy, destination)
        end
      end
      publish(work, '迁移已有发布作品') if active?(work) && work.is_published && work.published_work_version_id.nil?
    end
  end
end

# Sinatra serves static files before before-filters. Keep legacy work aliases
# inaccessible even when a stale public copy exists.
class WorkStorageGuard
  def initialize(app)
    @app = app
  end

  def call(env)
    path = Rack::Utils.unescape_path(env['PATH_INFO'].to_s)
    parts = path.split('/').reject(&:empty?)
    if %w[sites sites_test deleted_sites banned_sites site_screenshots site_screenshots_test site_thumbnails site_thumbnails_test].include?(parts[0])
      work = Site[username: parts[3]]
      return [404, {'content-type' => 'text/plain', 'cache-control' => 'no-store'}, ['Not found']] if work&.work?
    end
    @app.call(env)
  rescue ArgumentError
    [400, {'content-type' => 'text/plain'}, ['Invalid path']]
  end
end
