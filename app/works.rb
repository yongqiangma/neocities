# frozen_string_literal: true

get '/works' do
  @title = 'Works'
  @page = params[:page].to_i
  @page = 1 if @page < 1

  dataset = Site.where(is_work: true, is_published: true)
                .exclude(is_deleted: true)
                .exclude(is_banned: true)
                .order(Sequel.desc(:published_at), Sequel.desc(:created_at))

  @works = dataset.paginate(@page, 24)
  erb :'works'
end

get '/w/:slug' do
  work = find_public_work(params[:slug])
  redirect work.work_public_path
end

get '/w/:slug/' do
  work = find_public_work(params[:slug])
  serve_work_file(work, 'index.html')
end

get '/w/:slug/*' do
  work = find_public_work(params[:slug])
  serve_work_file(work, params[:splat].first)
end

def find_public_work(slug)
  work = Site[username: slug.to_s]
  not_found if work.nil? || work.is_deleted || work.is_banned
  not_found unless work.work? && work.published?

  owner = work.parent
  not_found if owner && (owner.is_deleted || owner.is_banned)

  work
end

def serve_work_file(work, requested_path)
  path = requested_path.to_s.sub(%r{\A/+}, '')
  path = 'index.html' if path.empty?
  path = "#{path}index.html" if path.end_with?('/')

  not_found if work.invalid_path?(path)

  begin
    scrubbed = work.scrubbed_path(path)
  rescue ArgumentError
    not_found
  end

  not_found if scrubbed.empty?

  full_path = work.files_path(scrubbed)
  if File.directory?(full_path)
    scrubbed = File.join(scrubbed, 'index.html')
    full_path = work.files_path(scrubbed)
  end

  not_found unless File.file?(full_path)

  root = File.expand_path(work.files_path)
  resolved = File.expand_path(full_path)
  not_found unless resolved == root || resolved.start_with?("#{root}#{File::SEPARATOR}")

  content_type Rack::Mime.mime_type(File.extname(resolved), 'application/octet-stream')
  # User-uploaded HTML/JS must not run with the application's origin. The
  # sandbox directive gives it an opaque origin; production should additionally
  # serve works from a separate host (for example works.example.com).
  headers 'Content-Security-Policy' => 'sandbox allow-scripts allow-forms allow-popups allow-modals allow-downloads',
          'X-Content-Type-Options' => 'nosniff',
          'Cache-Control' => 'public, max-age=60'
  send_file resolved
end
