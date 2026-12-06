# frozen_string_literal: true

get '/my/works' do
  require_work_login
  @title = '我的作品'
  @status = %w[draft published offline].include?(params[:status]) ? params[:status] : 'all'
  dataset = Site.where(parent_site_id: current_site.owner.id, is_work: true, is_deleted: false, is_banned: false)
  dataset = dataset.where(is_published: true) if @status == 'published'
  dataset = dataset.where(is_published: false, published_work_version_id: nil) if @status == 'draft'
  dataset = dataset.where(is_published: false).exclude(published_work_version_id: nil) if @status == 'offline'
  @works = dataset.order(Sequel.desc(:updated_at), Sequel.desc(:id)).paginate([params[:page].to_i, 1].max, 24)
  erb :'works/mine', layout: :'works/layout'
end

get '/my/works/new' do
  require_work_login
  @title = '创建作品'
  erb :'works/new', layout: :'works/layout'
end

post '/my/works' do
  require_work_login
  begin
    work = WorkPublication.create(current_site.owner, params[:slug], params[:title])
    flash[:success] = '已创建私密草稿，可以上传文件或编辑首页。'
    redirect "/my/works/#{work.username}"
  rescue WorkPublication::Error, Sequel::ValidationFailed => error
    flash[:error] = error.message
    redirect '/my/works/new'
  end
end

get '/my/works/:slug' do
  @work = require_managed_work
  @title = "管理 · #{work_display_title(@work)}"
  @files = WorkPublication.files(@work)
  @versions = WorkVersion.where(site_id: @work.id).order(Sequel.desc(:number)).all
  @grants = WorkGrant.where(site_id: @work.id).all
  erb :'works/manage', layout: :'works/layout'
end

get '/my/works/:slug/file' do
  @work = require_managed_work
  @path = params[:path].to_s
  begin
    source = WorkPublication.file(WorkPublication.draft(@work), @path)
    not_found unless source
    halt 415, '该文件不能作为文本编辑' unless editable_work_file?(@path)
    halt 413, '在线编辑限 1 MB，请使用文件上传' if File.size(source) > 1_000_000
    @content = File.read(source, encoding: 'UTF-8')
    halt 415, '文件不是有效的 UTF-8 文本' unless @content.valid_encoding?
    @title = "编辑 · #{@path}"
    erb :'works/editor', layout: :'works/layout'
  rescue WorkPublication::Error
    not_found
  end
end

post '/my/works/:slug/file' do
  work = require_managed_work
  halt 415, '该文件不能作为文本编辑' unless editable_work_file?(params[:path].to_s)
  halt 413, '在线编辑限 1 MB，请使用文件上传' if params[:content].to_s.bytesize > 1_000_000
  file = Tempfile.new('work-edit')
  begin
    file.write(params[:content].to_s)
    file.flush
    results = work.store_files([{filename: params[:path].to_s, tempfile: file}])
    verify_work_upload!(results)
    flash[:success] = '草稿已保存，当前发布版本未改变。'
  rescue WorkPublication::Error => error
    flash[:error] = error.message
  rescue SystemCallError, IOError
    flash[:error] = '文件保存失败，请重试；发布版本未改变。'
  ensure
    file.close!
  end
  redirect "/my/works/#{work.username}"
end

post '/my/works/:slug/upload' do
  work = require_managed_work
  begin
    uploads = Array(params[:files])
    paths = Array(params[:paths])
    entries = uploads.each_with_index.map do |upload, index|
      raise WorkPublication::Error, '无效的上传文件' unless upload.is_a?(Hash) && upload[:tempfile]
      {filename: paths[index].to_s.empty? ? upload[:filename] : paths[index], tempfile: upload[:tempfile]}
    end
    verify_work_upload!(work.store_files(entries))
    flash[:success] = '文件已上传到草稿，发布前不会改变线上版本。'
  rescue WorkPublication::Error => error
    flash[:error] = error.message
  rescue SystemCallError, IOError
    flash[:error] = '上传中断，部分草稿文件可能已更新，请检查后重试；发布版本未改变。'
  end
  redirect "/my/works/#{work.username}"
end

post '/my/works/:slug/settings' do
  work = require_managed_work
  begin
    WorkPublication.metadata(work, params)
    flash[:success] = '基本信息与访问权限已更新。'
  rescue WorkPublication::Error => error
    flash[:error] = error.message
  end
  redirect "/my/works/#{work.username}"
end

post '/my/works/:slug/publish' do
  work = require_managed_work
  begin
    WorkPublication.publish(work, params[:note])
    flash[:success] = "已发布版本 v#{WorkPublication.version(work).number}。"
  rescue WorkPublication::Error => error
    flash[:error] = error.message
  end
  redirect "/my/works/#{work.username}"
end

post '/my/works/:slug/unpublish' do
  work = require_managed_work
  WorkPublication.unpublish(work)
  flash[:success] = '已撤回发布，作品与资源不再可访问；草稿和历史版本仍保留。'
  redirect "/my/works/#{work.username}"
end

post '/my/works/:slug/rollback' do
  work = require_managed_work
  begin
    WorkPublication.rollback(work, params[:version])
    flash[:success] = "已恢复发布版本 v#{WorkPublication.version(work).number}，草稿未改变。"
  rescue WorkPublication::Error => error
    flash[:error] = error.message
  end
  redirect "/my/works/#{work.username}"
end

post '/my/works/:slug/grants' do
  work = require_managed_work
  viewer = Site[username: params[:username].to_s.strip.downcase]
  if viewer && WorkPublication.active?(viewer) && WorkPublication.active?(viewer.owner)
    WorkGrant.find_or_create(site_id: work.id, viewer_id: viewer.owner.id) { |grant| grant.created_at = Time.now }
    flash[:success] = '已添加查看用户；设置为“指定用户”后生效。'
  else
    flash[:error] = '找不到有效用户。'
  end
  redirect "/my/works/#{work.username}"
end

post '/my/works/:slug/grants/revoke' do
  work = require_managed_work
  WorkGrant.where(site_id: work.id, id: params[:grant_id].to_i).delete
  flash[:success] = '已移除指定查看授权。公开或登录用户可见作品仍按其可见范围访问。'
  redirect "/my/works/#{work.username}"
end

get '/preview/:slug/' do
  work = require_managed_work
  authorize_work_assets(work, 'draft') if current_site
  serve_work_file(WorkPublication.draft(work), 'index.html')
end

get '/preview/:slug/*' do
  work = require_managed_work
  authorize_work_assets(work, 'draft') if current_site
  serve_work_file(WorkPublication.draft(work), params[:splat].first)
end

def require_managed_work
  work = Site[username: params[:slug].to_s]
  viewer = current_site
  if work && request.path.start_with?('/preview/')
    viewer ||= WorkPublication.cookie_viewer(work, request.cookies["work_draft_#{work.id}"], 'draft')
  end
  unless viewer
    session[:site_transfer_return_to] = request.path if request.get?
    redirect '/signin'
  end
  not_found unless work&.work? && WorkPublication.owned?(work, viewer) &&
                   WorkPublication.active?(work) && WorkPublication.active?(work.owner)
  work
end

def editable_work_file?(path)
  %w[.html .htm .css .js .mjs .json .txt .md .svg .xml .csv].include?(File.extname(path).downcase)
end

def require_work_login
  return if signed_in?
  session[:site_transfer_return_to] = request.path if request.get?
  redirect '/signin'
end

def verify_work_upload!(results)
  raise WorkPublication::Error, results[:message] if results.is_a?(Hash) && results[:error]
  raise WorkPublication::Error, '部分文件上传失败，请检查后重试；发布版本未改变。' if results.is_a?(Array) && results.include?(false)
end

def work_status(work)
  return '已发布' if work.is_published
  work.published_work_version_id ? '已下线' : '草稿'
end

def work_h(value)
  Rack::Utils.escape_html(value.to_s)
end
