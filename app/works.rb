# frozen_string_literal: true
WorkPublication.migrate_legacy! unless ENV['RACK_ENV'] == 'test'

get '/works' do
  @title = '作品广场'
  @page = [params[:page].to_i, 1].max
  @q = params[:q].to_s.strip[0, 100]
  @tag = params[:tag].to_s.strip[0, 24]
  @sort = params[:sort] == 'title' ? 'title' : 'latest'
  dataset = WorkPublication.visible_dataset(current_site)
  unless @q.empty?
    escaped = @q.gsub(/[\\%_]/) { |character| "\\#{character}" }
    pattern = "%#{escaped}%"
    dataset = dataset.where(Sequel.ilike(:title, pattern) | Sequel.ilike(:username, pattern) |
                            Sequel.ilike(:work_description, pattern))
  end
  dataset = dataset.where(Sequel.lit('work_tags::jsonb @> ?::jsonb', JSON.generate([@tag]))) unless @tag.empty?
  dataset = @sort == 'title' ? dataset.order(:title, :id) : dataset.order(Sequel.desc(:published_at), Sequel.desc(:id))
  @works = dataset.paginate(@page, 24)
  erb :'works', layout: :'works/layout'
end

get '/works/:slug' do
  @work = find_public_work(params[:slug])
  @title = work_display_title(@work)
  erb :'works/detail', layout: :'works/layout'
end

get '/works/:slug/download' do
  work = find_public_work(params[:slug])
  not_found unless WorkPublication.owned?(work, current_site) || work.work_source_download
  version = WorkPublication.version(work)
  root = WorkPublication.version_root(work, version)
  temporary = Tempfile.new(['work-source', '.zip'])
  (request.env['rack.tempfiles'] ||= []) << temporary
  Zip::OutputStream.open(temporary.path) do |zip|
    Dir.glob(File.join(root, '**', '*'), File::FNM_DOTMATCH).sort.each do |path|
      next unless File.file?(path)
      relative = path.delete_prefix(root + '/')
      source = WorkPublication.file(root, relative)
      next unless source
      zip.put_next_entry(relative)
      File.open(source, 'rb') { |file| IO.copy_stream(file, zip) }
    end
  end
  headers 'Cache-Control' => 'no-store'
  send_file temporary.path, type: 'application/zip', disposition: 'attachment',
            filename: "#{work.username}-v#{version.number}.zip"
end

get '/w/:slug' do
  work = find_public_work(params[:slug])
  redirect work.work_public_path
end

get '/w/:slug/' do
  work = find_public_work(params[:slug])
  authorize_work_assets(work, 'published') if current_site
  serve_work_file(WorkPublication.version_root(work), 'index.html')
end

get '/w/:slug/*' do
  work = find_public_work(params[:slug])
  authorize_work_assets(work, 'published') if current_site
  serve_work_file(WorkPublication.version_root(work), params[:splat].first)
end

def find_public_work(slug)
  work = Site[username: slug.to_s]
  viewer = current_site
  viewer ||= WorkPublication.cookie_viewer(work, request.cookies["work_published_#{work.id}"], 'published') if work
  not_found unless work&.work? && work.is_published && work.published_work_version_id &&
                   WorkPublication.readable?(work, viewer)
  work
end

def serve_work_file(root, path)
  not_found unless root
  resolved = WorkPublication.file(root, path)
  not_found unless resolved
  content_type Rack::Mime.mime_type(File.extname(resolved), 'application/octet-stream')
  headers 'Content-Security-Policy' => 'sandbox allow-scripts allow-forms allow-popups allow-modals allow-downloads',
          'X-Content-Type-Options' => 'nosniff',
          'Cache-Control' => 'no-store'
  send_file resolved
rescue WorkPublication::Error
  not_found
end

def authorize_work_assets(work, mode)
  path = mode == 'draft' ? "/preview/#{work.username}/" : work.work_public_path
  response.set_cookie("work_#{mode}_#{work.id}", value: WorkPublication.access_cookie(work, current_site, mode),
                      path: path, httponly: true, secure: true, same_site: :none, max_age: 600)
end
