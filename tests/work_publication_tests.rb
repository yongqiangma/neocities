# frozen_string_literal: true
require_relative './environment'
require 'rack/test'
require 'tempfile'

ENV['CI'] = 'true'

describe 'work publication platform' do
  include Rack::Test::Methods

  def app
    Sinatra::Application
  end

  before do
    clear_cookies
    header 'Authorization', nil
    @owner = Site.create(Fabricate.attributes_for(:site).merge(updated_at: Time.now, site_updated_at: Time.now))
    @viewer = Site.create(Fabricate.attributes_for(:site).merge(updated_at: Time.now, site_updated_at: Time.now))
    @work = WorkPublication.create(@owner, "platform-#{SecureRandom.hex(5)}", 'Test Work')
    put_draft('index.html', '<html><body>version one</body></html>')
    put_draft('assets/app.css', 'body { color: green; }')
    WorkPublication.metadata(@work, {visibility: 'public'})
  end

  def put_draft(path, content)
    tempfile = Tempfile.new('work-test')
    tempfile.write(content)
    tempfile.flush
    result = @work.store_files([{filename: path, tempfile: tempfile}])
    raise result.inspect if result.is_a?(Hash)
  ensure
    tempfile.close! if tempfile
  end

  def session_for(site)
    {'rack.session' => {'id' => site.id, 'session_version' => site.session_version, '_csrf_token' => 'platform-csrf'}}
  end

  it 'publishes immutable HTML and assets while draft edits remain private' do
    WorkPublication.publish(@work, 'first')
    put_draft('index.html', '<html><body>version two draft</body></html>')
    put_draft('assets/app.css', 'body { color: red; }')
    get @work.work_public_path
    _(last_response.status).must_equal 200
    _(last_response.body).must_include 'version one'
    _(last_response.body).wont_include 'version two'
    get "#{@work.work_public_path}assets/app.css"
    _(last_response.body).must_include 'green'
    WorkPublication.publish(@work, 'second')
    get @work.work_public_path
    _(last_response.body).must_include 'version two'
    _(WorkPublication.version(@work).number).must_equal 2
  end

  it 'rolls back publication without overwriting the draft' do
    WorkPublication.publish(@work)
    put_draft('index.html', 'second')
    WorkPublication.publish(@work)
    WorkPublication.rollback(@work, 1)
    get @work.work_public_path
    _(last_response.body).must_include 'version one'
    _(File.read(@work.files_path('index.html'))).must_equal 'second'
  end

  it 'keeps the existing publication when a new snapshot cannot be made' do
    WorkPublication.publish(@work)
    previous = @work.published_work_version_id
    FileUtils.rm(@work.files_path('index.html'))
    _ { WorkPublication.publish(@work) }.must_raise WorkPublication::Error
    _(@work.refresh.published_work_version_id).must_equal previous
    get @work.work_public_path
    _(last_response.status).must_equal 200
    _(last_response.body).must_include 'version one'
  end

  it 'removes page and asset access on unpublish' do
    WorkPublication.publish(@work)
    WorkPublication.unpublish(@work)
    get @work.work_public_path
    _(last_response.status).must_equal 404
    get "#{@work.work_public_path}assets/app.css"
    _(last_response.status).must_equal 404
    _(WorkVersion.where(site_id: @work.id).count).must_equal 1
  end

  it 'hides private works from anonymous searches and files' do
    WorkPublication.metadata(@work, {visibility: 'private'})
    WorkPublication.publish(@work)
    get '/works', q: @work.username
    _(last_response.body).wont_include @work.work_public_path
    get @work.work_public_path
    _(last_response.status).must_equal 404
    get "#{@work.work_public_path}assets/app.css"
    _(last_response.status).must_equal 404
  end

  it 'uses account-based specified grants without giving management access' do
    WorkPublication.metadata(@work, {visibility: 'specified'})
    WorkPublication.publish(@work)
    _(WorkPublication.readable?(@work, @viewer)).must_equal false
    grant = WorkGrant.create(site_id: @work.id, viewer_id: @viewer.id, created_at: Time.now)
    _(WorkPublication.readable?(@work, @viewer)).must_equal true
    _(WorkPublication.owned?(@work, @viewer)).must_equal false
    grant.delete
    _(WorkPublication.readable?(@work, @viewer)).must_equal false
  end

  it 'requires a valid signed-in user for internal works' do
    WorkPublication.metadata(@work, {visibility: 'internal'})
    WorkPublication.publish(@work)
    _(WorkPublication.readable?(@work, nil)).must_equal false
    _(WorkPublication.readable?(@work, @viewer)).must_equal true
    @viewer.update(is_banned: true)
    _(WorkPublication.readable?(@work, @viewer)).must_equal false
  end

  it 'filters tags and escapes literal search wildcard characters' do
    WorkPublication.metadata(@work, {tags: '原型, 网站, 原型', description: 'A literal 100% _match'})
    WorkPublication.publish(@work)
    get '/works', tag: '原型', q: '100%'
    _(last_response.status).must_equal 200
    _(last_response.body).must_include "/works/#{@work.username}"
    get '/works', tag: 'no-such-tag'
    _(last_response.body).wont_include "/works/#{@work.username}"
  end

  it 'does not expose works through the old public filesystem alias' do
    WorkPublication.publish(@work)
    legacy = "/sites_test/#{Site.sharding_dir(@work.username)}/#{@work.username}/index.html"
    get legacy
    _(last_response.status).must_equal 404
  end

  it 'rejects traversal and symlink files' do
    WorkPublication.publish(@work)
    get "/w/#{@work.username}/%2e%2e/config.yml"
    _(last_response.status).must_equal 404
    link = @work.files_path('secret.txt')
    File.symlink(File.expand_path('config.yml'), link)
    _ { WorkPublication.publish(@work) }.must_raise WorkPublication::Error
    FileUtils.rm(link)
  end

  it 'keeps preview private and does not cache published files' do
    WorkPublication.publish(@work)
    get "/preview/#{@work.username}/"
    _(last_response.status).must_equal 302
    get @work.work_public_path
    _(last_response.headers['Cache-Control']).must_equal 'no-store'
    _(last_response.headers['Content-Security-Policy']).must_include 'sandbox'
  end

  it 'controls published source download and never includes draft content' do
    WorkPublication.publish(@work)
    get "/works/#{@work.username}/download"
    _(last_response.status).must_equal 404
    WorkPublication.metadata(@work, {source_download: '1'})
    put_draft('index.html', 'secret draft')
    get "/works/#{@work.username}/download"
    _(last_response.status).must_equal 200
    Zip::File.open_buffer(last_response.body) do |zip|
      _(zip.read('index.html')).must_include 'version one'
      _(zip.read('index.html')).wont_include 'secret draft'
      _(zip.read('assets/app.css')).must_include 'green'
    end
  end

  it 'rejects browser mutations without a CSRF token' do
    post "/my/works/#{@work.username}/publish"
    _(last_response.status).must_equal 403
    _(WorkVersion.where(site_id: @work.id).count).must_equal 0
  end

  it 'validates metadata before making any changes' do
    _ { WorkPublication.metadata(@work, {title: 'Changed', visibility: 'invalid'}) }.must_raise WorkPublication::Error
    _(@work.refresh.title).must_equal 'Test Work'
    _ { WorkPublication.metadata(@work, {tags: (1..9).map(&:to_s).join(',')}) }.must_raise WorkPublication::Error
  end

  it 'renders management pages and saves a draft through authenticated forms' do
    get "/my/works/#{@work.username}", {}, session_for(@owner)
    _(last_response.status).must_equal 200
    _(last_response.body).must_include 'name="csrf_token"'
    get "/my/works/#{@work.username}/file", {path: 'index.html'}, session_for(@owner)
    _(last_response.status).must_equal 200
    post "/my/works/#{@work.username}/file", {path: 'index.html', content: '<h1>form draft</h1>', csrf_token: 'platform-csrf'}, session_for(@owner)
    _(last_response.status).must_equal 302
    _(File.read(@work.files_path('index.html'))).must_include 'form draft'
    post "/my/works/#{@work.username}/publish", {note: 'UI publication', csrf_token: 'platform-csrf'}, session_for(@owner)
    _(last_response.status).must_equal 302
    get @work.work_public_path
    _(last_response.body).must_include 'form draft'
  end

  it 'denies management and preview to granted viewers but serves authorized assets' do
    WorkPublication.metadata(@work, {visibility: 'specified'})
    WorkPublication.publish(@work)
    WorkGrant.create(site_id: @work.id, viewer_id: @viewer.id, created_at: Time.now)
    get "#{@work.work_public_path}assets/app.css", {}, session_for(@viewer)
    _(last_response.status).must_equal 200
    get "/my/works/#{@work.username}", {}, session_for(@viewer)
    _(last_response.status).must_equal 404
    get "/preview/#{@work.username}/", {}, session_for(@viewer)
    _(last_response.status).must_equal 404
    post "/my/works/#{@work.username}/publish", {csrf_token: 'platform-csrf'}, session_for(@viewer)
    _(last_response.status).must_equal 404
  end

  it 'creates private drafts and supports settings and grants through forms' do
    get '/my/works/new', {}, session_for(@owner)
    _(last_response.status).must_equal 200
    slug = "form-#{SecureRandom.hex(4)}"
    post '/my/works', {slug: slug, title: 'Created from form', csrf_token: 'platform-csrf'}, session_for(@owner)
    _(last_response.status).must_equal 302
    work = Site[username: slug]
    _(work.work_visibility).must_equal 'private'
    post "/my/works/#{slug}/settings", {title: 'Updated', description: 'Description', tags: 'Tool, Demo',
                                      visibility: 'specified', source_download: '1', csrf_token: 'platform-csrf'}, session_for(@owner)
    _(last_response.status).must_equal 302
    _(work.refresh.title).must_equal 'Updated'
    _(WorkPublication.tags(work)).must_equal ['Tool', 'Demo']
    post "/my/works/#{slug}/grants", {username: @viewer.username, csrf_token: 'platform-csrf'}, session_for(@owner)
    _(last_response.status).must_equal 302
    _(WorkGrant.where(site_id: work.id, viewer_id: @viewer.id).count).must_equal 1
  end

  it 'does not leak private metadata through legacy site profiles' do
    get "/site/#{@work.username}"
    _(last_response.status).must_equal 404
    get "/site/%70#{@work.username[1..]}.rss"
    _(last_response.status).must_equal 404
    get "/site/#{@work.username}.rss"
    _(last_response.status).must_equal 404
  end

  it 'bounds sandbox resource cookies to one work and current authorization' do
    WorkPublication.metadata(@work, {visibility: 'specified'})
    WorkPublication.publish(@work)
    grant = WorkGrant.create(site_id: @work.id, viewer_id: @viewer.id, created_at: Time.now)
    cookie = WorkPublication.access_cookie(@work, @viewer, 'published')
    _(WorkPublication.cookie_viewer(@work, cookie, 'published').id).must_equal @viewer.id
    _(WorkPublication.cookie_viewer(@work, cookie, 'draft')).must_be_nil
    _(WorkPublication.cookie_viewer(@work, cookie + 'tampered', 'published')).must_be_nil
    grant.delete
    _(WorkPublication.cookie_viewer(@work, cookie, 'published')).must_be_nil
    draft_cookie = WorkPublication.access_cookie(@work, @owner, 'draft')
    _(@work.refresh.work_visibility).must_equal 'specified'
    _(WorkPublication.cookie_viewer(@work, draft_cookie, 'draft').id).must_equal @owner.id
    @owner.update(session_version: @owner.session_version + 1)
    _(WorkPublication.cookie_viewer(@work, draft_cookie, 'draft')).must_be_nil
  end

  it 'uploads nested files through the browser multipart endpoint' do
    tempfile = Tempfile.new(['work-folder', '.css'])
    tempfile.write('body { color: purple; }')
    tempfile.flush
    uploaded = Rack::Test::UploadedFile.new(tempfile.path, 'text/css')
    post "/my/works/#{@work.username}/upload",
         {files: [uploaded], paths: ['nested/folder.css'], csrf_token: 'platform-csrf'}, session_for(@owner)
    _(last_response.status).must_equal 302
    _(File.read(@work.files_path('nested/folder.css'))).must_include 'purple'
  ensure
    tempfile.close! if tempfile
  end

  it 'sends anonymous managers to sign in instead of the legacy homepage' do
    get '/my/works'
    _(last_response.status).must_equal 302
    _(URI(last_response.headers['Location']).path).must_equal '/signin'
  end

  it 'rejects a whole upload before writing when parent paths conflict' do
    put_draft('blocked', 'a file, not a directory')
    before_size = @work.refresh.space_used
    first = Tempfile.new('work-valid')
    second = Tempfile.new('work-conflict')
    first.write('valid file')
    second.write('conflict')
    [first, second].each(&:flush)
    result = @work.store_files([{filename: 'normal.txt', tempfile: first}, {filename: 'blocked/child.txt', tempfile: second}])
    _(result[:error_type]).must_equal 'parent_path_conflict'
    _(File.exist?(@work.files_path('normal.txt'))).must_equal false
    _(@work.refresh.space_used).must_equal before_size
    result = @work.store_files([{filename: 'incoming', tempfile: first}, {filename: 'incoming/child.txt', tempfile: second}])
    _(result[:error_type]).must_equal 'parent_path_conflict'
    _(File.exist?(@work.files_path('incoming'))).must_equal false
  ensure
    first.close! if first
    second.close! if second
  end

  it 'reconciles space accounting if a filesystem failure interrupts an upload' do
    tempfile = Tempfile.new('work-interrupted')
    tempfile.write('first successful entry')
    tempfile.flush
    original = @work.method(:store_file)
    calls = 0
    @work.define_singleton_method(:store_file) do |path, uploaded, options={}|
      calls += 1
      raise Errno::ENOSPC if calls == 2
      original.call(path, uploaded, options)
    end
    _ { @work.store_files([{filename: 'first.txt', tempfile: tempfile}, {filename: 'second.txt', tempfile: tempfile}]) }.must_raise Errno::ENOSPC
    _(File.file?(@work.files_path('first.txt'))).must_equal true
    _(@work.refresh.space_used).must_equal @work.site_files_dataset.sum(:size)
  ensure
    tempfile.close! if tempfile
  end

  it 'preserves the previous draft and hash when copying fails midway' do
    old_content = File.read(@work.files_path('index.html'))
    old_record = @work.site_files_dataset.where(path: 'index.html').first
    old_hash = old_record.sha1_hash
    before_size = @work.refresh.space_used
    uploaded = Tempfile.new('work-copy-failure')
    uploaded.write('<html>new draft that must not replace the old file</html>')
    uploaded.flush
    original_copy = FileUtils.method(:cp)
    interrupted_copy = proc do |source, destination, **options|
      if destination.to_s.include?('.work-write-')
        File.write(destination, 'partial')
        raise Errno::ENOSPC
      end
      original_copy.call(source, destination, **options)
    end
    begin
      FileUtils.define_singleton_method(:cp, interrupted_copy)
      _ { @work.store_files([{filename: 'index.html', tempfile: uploaded}]) }.must_raise Errno::ENOSPC
    ensure
      FileUtils.define_singleton_method(:cp, original_copy)
    end
    _(File.read(@work.files_path('index.html'))).must_equal old_content
    _(old_record.refresh.sha1_hash).must_equal old_hash
    _(@work.refresh.space_used).must_equal before_size
    _(Dir.glob(File.join(@work.files_path, '.work-write-*'))).must_be_empty
  ensure
    uploaded.close! if uploaded
  end

  it 'migrates deleted legacy files and restores their publication safely' do
    legacy = File.join(Site::DELETED_SITES_ROOT, Site.sharding_dir(@work.username), @work.username)
    FileUtils.mkdir_p(File.dirname(legacy))
    FileUtils.mv(WorkPublication.draft(@work), legacy)
    @work.update(is_deleted: true, is_published: true)
    WorkPublication.migrate_legacy!
    _(File.file?(@work.deleted_files_path('index.html'))).must_equal true
    _(@work.undelete!).must_equal true
    _(@work.refresh.published_work_version_id).wont_be_nil
    get @work.work_public_path
    _(last_response.status).must_equal 200
    _(last_response.body).must_include 'version one'
  end
end
