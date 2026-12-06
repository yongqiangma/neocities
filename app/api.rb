require 'base64'
require 'rack/mime'
require 'time'

get '/api' do
  @title = 'Developers API'
  @description = 'Use the Neocities API to upload files and manage your site programmatically.'
  erb :'api'
end

post '/api/upload_hash' do
  require_api_credentials
  res = {}
  files = []

  params.each do |path, sha1_hash|
    unless sha1_hash.is_a?(String)
      api_error 400, 'nested_parameters_not_allowed', 'nested parameters are not allowed; each path must directly map to a SHA-1 hash string'
    end
  end

  params.each do |k,v|
    res[k] = current_site.sha1_hash_match? k, v
  end
  api_success files: res
end

get '/api/list' do
  require_api_credentials

  files = []

  if params[:path].nil? || params[:path].empty? || params[:path] == '/'
    file_list = current_site.site_files
  else
    file_list = current_site.file_list params[:path]
  end

  file_list.each do |file|
    new_file = {}
    new_file[:path] = file[:path]
    new_file[:is_directory] = file[:is_directory]
    new_file[:size] = file[:size] unless file[:is_directory]
    new_file[:created_at] = file[:created_at].rfc2822
    new_file[:updated_at] = file[:updated_at].rfc2822
    new_file[:sha1_hash] = file[:sha1_hash] unless file[:is_directory]
    files << new_file
  end

  files.each {|f| f[:path].sub!(/^\//, '')}

  api_success files: files
end

get '/api/download' do
  require_api_credentials

  api_error 400, 'missing_path', 'you must provide path' if params[:path].blank?
  api_error 400, 'bad_path', 'path must be a string' unless params[:path].is_a?(String)
  api_error 400, 'bad_path', 'path is not valid' if params[:path].include?('..') || current_site.invalid_path?(params[:path])

  begin
    path = current_site.scrubbed_path params[:path]
  rescue ArgumentError
    api_error 400, 'bad_path', 'path is not valid'
  end

  site_file = current_site.site_files_dataset.where(path: path).first
  api_error 400, 'missing_file', "could not find #{path}" if site_file.nil?
  api_error 400, 'cannot_download_directory', 'cannot download a directory' if site_file.is_directory

  file_path = current_site.files_path path
  api_error 400, 'missing_file', "could not find #{path}" unless File.file?(file_path)

  last_modified = site_file.updated_at || site_file.created_at || File.mtime(file_path)
  headers 'Last-Modified' => last_modified.httpdate,
          'ETag' => %("#{site_file.sha1_hash}"),
          'Cache-Control' => 'private, no-store'

  send_file file_path, type: Rack::Mime.mime_type(File.extname(path), 'application/octet-stream')
end

def extract_files(params, files = [])
  # Check if the entire input is directly an array of files
  if params.is_a?(Array)
    params.each do |item|
      # Call extract_files on each item if it's an Array or Hash to handle nested structures
      if item.is_a?(Array) || item.is_a?(Hash)
        extract_files(item, files)
      end
    end
  elsif params.is_a?(Hash)
    params.each do |key, value|
      # If the value is a Hash and contains a :tempfile key, it's considered an uploaded file.
      if value.is_a?(Hash) && value.has_key?(:tempfile) && !value[:tempfile].nil?
        files << {filename: value[:name], tempfile: value[:tempfile]}
      elsif value.is_a?(Array)
        value.each do |val|
          if val.is_a?(Hash) && val.has_key?(:tempfile) && !val[:tempfile].nil?
            # Directly add the file info if it's an uploaded file within an array
            files << {filename: val[:name], tempfile: val[:tempfile]}
          elsif val.is_a?(Hash) || val.is_a?(Array)
            # Recursively search for more files if the element is a Hash or Array
            extract_files(val, files)
          end
        end
      elsif value.is_a?(Hash)
        # Recursively search for more files if the value is a Hash
        extract_files(value, files)
      end
    end
  end
  files
end

post '/api/upload' do
  require_api_credentials
  files = extract_files params
  target_site = current_site

  if !params[:username].blank?
    site = Site[username: params[:username]]

    if site.nil? || site.is_deleted
      api_error 400, 'site_not_found', "could not find site"
    end

    if site.owned_by?(current_site)
      target_site = site
    else
      api_error 400, 'site_not_allowed', "not allowed to change this site with your current logged in site"
    end
  end

  results = target_site.store_files files

  if results.is_a?(Hash) && results[:error]
    api_error 400, results[:error_type], results[:message]
  end

  if results.is_a?(Array)
    success_count = results.count(true)
    unchanged_count = results.count(:unchanged)
    failure_count = results.count(false)
    total = results.length
    change_attempts = total - unchanged_count

    if failure_count == total
      api_error 500, 'upload_failed', 'all files failed to upload'
    elsif failure_count > 0
      message_parts = []
      if success_count > 0
        denominator = change_attempts.zero? ? total : change_attempts
        message_parts << "#{success_count} of #{denominator} file(s) uploaded"
      end
      message_parts << "#{unchanged_count} file(s) already up to date" if unchanged_count > 0
      message_parts << "#{failure_count} file(s) failed" if failure_count > 0
      api_success message_parts.join(', ')
    elsif success_count > 0
      if unchanged_count > 0
        api_success "#{success_count} file(s) uploaded, #{unchanged_count} already up to date"
      else
        api_success 'your file(s) have been successfully uploaded'
      end
    else
      api_success 'no changes, files already up to date'
    end
  else
    api_success 'your file(s) have been successfully uploaded'
  end
end

post '/api/rename' do
  require_api_credentials

  api_error 400, 'missing_arguments', 'you must provide path and new_path' if params[:path].blank? || params[:new_path].blank?

  path = current_site.scrubbed_path params[:path]
  new_path = current_site.scrubbed_path params[:new_path]

  unless path.is_a?(String)
    api_error 400, 'bad_path', "#{path} is not a valid path, cancelled renaming"
  end

  unless new_path.is_a?(String)
    api_error 400, 'bad_new_path', "#{new_path} is not a valid new_path, cancelled renaming"
  end

  site_file = current_site.site_files.select {|sf| sf.path == path}.first

  if site_file.nil?
    api_error 400, 'missing_file', "could not find #{path}"
  end

  res = site_file.rename new_path

  if res.first == true
    api_success "#{path} has been renamed to #{new_path}"
  else
    api_error 400, 'rename_error', res.last
  end
end

post '/api/delete' do
  require_api_credentials

  api_error 400, 'missing_filenames', 'you must provide files to delete' if params[:filenames].nil? || params[:filenames].empty?
  api_error 400, 'bad_filename', 'filenames must be an array, canceled deleting' unless params[:filenames].is_a?(Array)

  paths = []
  params[:filenames].each do |path|
    unless path.is_a?(String)
      api_error 400, 'bad_filename', "#{path} is not a valid filename, canceled deleting"
    end

    submitted_path = path

    begin
      path = current_site.scrubbed_path submitted_path
    rescue ArgumentError
      api_error 400, 'bad_filename', "#{submitted_path} is not a valid filename, canceled deleting"
    end

    if path.empty?
      api_error 400, 'cannot_delete_site_directory', 'cannot delete the root directory of the site'
    end

    if current_site.invalid_path?(submitted_path) || current_site.invalid_path?(path)
      api_error 400, 'bad_filename', "#{submitted_path} is not a valid filename, canceled deleting"
    end

    if path == 'index.html'
      api_error 400, 'cannot_delete_index', 'you cannot delete your index.html file, canceled deleting'
    end

    if !current_site.file_exists?(path)
      api_error 400, 'missing_files', "#{path} was not found on your site, canceled deleting"
    end

    paths << path
  end

  paths.each do |path|
    current_site.delete_file(path)
  end

  api_success 'file(s) have been deleted'
end

post '/api/create_directory' do
  dashboard_request = params[:from_dashboard] == 'true' && current_site && csrf_safe?

  require_api_credentials

  if params[:path].blank? && !dashboard_request
    api_error 400, 'missing_path', 'you must provide path'
  end

  path = if dashboard_request
    "#{params[:dir] || ''}/#{params[:name]}"
  else
    params[:path]
  end
  result = current_site.create_directory path

  if dashboard_request
    dashboard_dir = current_site.scrubbed_path(params[:dir])

    @api = false
    flash[:error] = result unless result == true
    redirect "/dashboard?dir=#{Rack::Utils.escape dashboard_dir}"
  end

  if result == true
    api_success 'directory has been created'
  else
    api_error 400, 'create_directory_error', result
  end
end

get '/api/info' do
  if params[:sitename]
    site = Site[username: params[:sitename]]
    api_error 400, 'site_not_found', "could not find site #{params[:sitename]}" if site.nil? || site.is_banned
    api_success api_info_for(site)
  else
    init_api_credentials
    api_success api_info_for(current_site)
  end
end

get '/api/key' do
  require_api_credentials
  current_site.generate_api_key! if current_site.api_key.blank?
  api_success api_key: current_site.api_key
end

def api_info_for(site)
  {
    info: {
      sitename: site.username,
      views: site.views,
      hits: site.hits,
      created_at: site.created_at.rfc2822,
      last_updated: site.site_updated_at ? site.site_updated_at.rfc2822 : nil,
      domain: site.domain,
      supporter: site.supporter?,
      tags: site.tags.collect {|t| t.name}
    }
  }
end

get '/api/works' do
  require_api_credentials

  owner = current_site.owner
  works = Site.where(parent_site_id: owner.id, is_work: true)
             .exclude(is_deleted: true)
             .exclude(is_banned: true)
             .order(Sequel.desc(:created_at))
             .all

  api_success works: works.collect {|work| work_json(work)}
end

post '/api/works' do
  require_api_credentials
  begin
    attributes = WorkPublication.metadata_attributes(params)
  rescue WorkPublication::Error => error
    api_error 400, 'invalid_metadata', error.message
  end

  slug = params[:slug].to_s.strip.downcase
  api_error 400, 'missing_slug', 'you must provide a slug' if slug.empty?
  api_error 400, 'invalid_slug', 'slugs may only contain letters, numbers and hyphens' unless Site.valid_username?(slug)

  owner = current_site.owner
  api_error 400, 'invalid_account', 'could not resolve the owning account' if owner.nil?

  if owner.account_sites_dataset.count >= Site::CHILD_SITES_MAX
    api_error 400, 'too_many_works', "accounts are limited to #{Site::CHILD_SITES_MAX} works"
  end

  if Site[username: slug]
    api_error 409, 'slug_taken', "the work slug #{slug} is already taken"
  end

  work = Site.new
  work.parent_site_id = owner.id
  work.username = slug
  work.is_work = true
  work.is_published = false

  unless work.valid?
    api_error 400, 'invalid_work', work.errors.first.last.first
  end

  begin
    work.save
  rescue Sequel::UniqueConstraintViolation
    api_error 409, 'slug_taken', "the work slug #{slug} is already taken"
  end

  # The new-site template writes its own <title>, so apply the requested title
  # after the initial files exist.
  work.update(attributes) unless attributes.empty?

  api_success work: work_json(work)
end

get '/api/works/:slug' do
  require_api_credentials
  work = find_owned_work(params[:slug])
  api_success work: work_json(work)
end

post '/api/works/:slug/settings' do
  require_api_credentials
  work = find_owned_work(params[:slug])
  begin
    WorkPublication.metadata(work, params)
  rescue WorkPublication::Error => error
    api_error 400, 'invalid_metadata', error.message
  end
  api_success work: work_json(work)
end

post '/api/works/:slug/publish' do
  require_api_credentials
  work = find_owned_work(params[:slug])

  unless work.file_exists?('index.html')
    api_error 400, 'missing_index', 'publishing requires an index.html at the site root'
  end
  begin
    attributes = WorkPublication.metadata_attributes(params)
    expected_version = nil
    if params.key?('expected_version')
      unless params[:expected_version].to_s.match?(/\A\d+\z/)
        api_error 400, 'invalid_version', 'expected_version must be a non-negative integer'
      end
      expected_version = params[:expected_version].to_i
    end
    file_paths = nil
    if params.key?('file_paths')
      begin
        file_paths = JSON.parse(params[:file_paths].to_s)
      rescue JSON::ParserError
        api_error 400, 'invalid_file_paths', 'file_paths must be a JSON array'
      end
      api_error 400, 'invalid_file_paths', 'file_paths must be a JSON array' unless file_paths.is_a?(Array)
    end
    expected_digest = params[:content_sha256]
    if expected_digest && !expected_digest.to_s.match?(/\A[0-9a-f]{64}\z/)
      api_error 400, 'invalid_content_digest', 'content_sha256 must be a SHA-256 hex digest'
    end
    WorkPublication.publish(work, params[:note], attributes: attributes, expected_version: expected_version,
                            file_paths: file_paths, expected_digest: expected_digest)
  rescue WorkPublication::Error => error
    api_error 400, 'publication_failed', error.message
  end

  api_success work: work_json(work), url: work_public_url(work)
end

post '/api/works/:slug/unpublish' do
  require_api_credentials
  work = find_owned_work(params[:slug])

  WorkPublication.unpublish(work)

  api_success work: work_json(work)
end

def find_owned_work(slug)
  api_error 400, 'missing_slug', 'you must provide a slug' if slug.to_s.strip.empty?

  work = Site[username: slug.to_s]
  api_error 404, 'work_not_found', "could not find work #{slug}" if work.nil? || work.is_deleted || work.is_banned

  unless work.is_work && work.owned_by?(current_site)
    api_error 403, 'work_not_allowed', 'this work does not belong to your account'
  end

  work
end

def work_json(work)
  {
    slug: work.username,
    owner: work.owner.username,
    title: work_display_title(work),
    published: work.is_published == true,
    visibility: work.work_visibility,
    description: work.work_description,
    tags: WorkPublication.tags(work),
    version: WorkPublication.version(work)&.number,
    published_at: work.published_at&.utc&.iso8601,
    created_at: work.created_at&.utc&.iso8601,
    updated_at: (work.site_updated_at || work.updated_at)&.utc&.iso8601,
    url: work.is_published == true ? work_public_url(work) : nil
  }
end

def work_public_url(work)
  "#{request.base_url}#{work.work_public_path}"
end

# Catch-all for missing api calls

get '/api/:name' do
  api_not_found
end

post '/api/:name' do
  api_not_found
end

def require_api_credentials
  if current_site && csrf_safe?
    api_error_invalid_auth unless current_site.required_validations_met?
    return true
  end

  if !request.env['HTTP_AUTHORIZATION'].nil?
    init_api_credentials
  else
    api_error_invalid_auth
  end
end

def init_api_credentials
  auth = request.env['HTTP_AUTHORIZATION']

  begin
    if bearer_match = auth.match(/^Bearer (.+)/)
      api_key = bearer_match.captures.first
      api_error_invalid_auth if api_key.nil? || api_key.empty?
    else
      user, pass = Base64.decode64(auth.match(/Basic (.+)/)[1]).split(':')
    end
  rescue
    api_error_invalid_auth
  end

  if defined?(api_key) && !api_key.blank?
    site = Site[api_key: api_key]
  elsif defined?(user) && defined?(pass)
    api_error_rate_limited if non_signin_password_auth_rate_limited?(user, request.ip)
    site = Site.get_with_identifier user
    if site && !site.non_signin_password_auth_allowed?
      api_error_invalid_auth Site::NON_SIGNIN_PASSWORD_AUTH_ERROR
    end
    unless site&.valid_password?(pass)
      record_failed_non_signin_password_auth user, request.ip
      api_error_invalid_auth
    end
    clear_failed_non_signin_password_auth user
  else
    api_error_invalid_auth
  end

  if site.nil? || site.is_banned || site.is_deleted || !(site.required_validations_met?)
    api_error_invalid_auth
  end

  DB['update sites set api_calls=api_calls+1 where id=?', site.id].first

  set_current_site site
end

def api_success(message_or_obj)
  output = {result: 'success'}

  if message_or_obj.is_a?(String)
    output[:message] = message_or_obj
  else
    output.merge! message_or_obj
  end

  api_response(200, output)
end

def api_response(status, output)
  halt status, JSON.pretty_generate(output)+"\n"
end

def api_error(status, error_type, message)
  api_response(status, result: 'error', error_type: error_type, message: message)
end

def api_error_invalid_auth(message='invalid credentials - please check your username and password (or your api key)')
  api_error 403, 'invalid_auth', message
end

def api_error_rate_limited
  headers 'Retry-After' => NON_SIGNIN_PASSWORD_AUTH_RATE_LIMIT_TTL.to_s
  api_error 429, 'rate_limited', 'too many authentication attempts - please try again later'
end

def api_not_found
  api_error 404, 'not_found', 'the requested api call does not exist'
end
