# frozen_string_literal: true
require_relative './environment.rb'
require 'rack/test'
require 'tempfile'

# Match the CI lane: skip the clamdscan dependency for uploads in tests.
ENV['CI'] = 'true'

describe 'works' do
  include Rack::Test::Methods

  def app
    Sinatra::Application
  end

  before do
    keys = $redis_cache.keys 'non_signin_password_auth:*'
    $redis_cache.del(*keys) unless keys.empty?
  end

  def create_site(opts={})
    site_attr = Fabricate.attributes_for :site
    @site = Site.create site_attr.merge(updated_at: Time.now, site_updated_at: Time.now).merge(opts)
    @user = site_attr[:username]
    @pass = site_attr[:password]
  end

  def res
    JSON.parse last_response.body, symbolize_names: true
  end

  def auth!
    basic_authorize @user, @pass
  end

  def upload(work, files)
    tempfiles = []
    entries = files.map do |path, content|
      tempfile = Tempfile.new
      tempfile.binmode
      tempfile.write content
      tempfile.flush
      tempfiles << tempfile
      {filename: path, tempfile: tempfile}
    end

    work.store_files entries
  ensure
    tempfiles.each(&:close!)
  end

  describe 'api' do
    it 'requires auth' do
      get '/api/works'
      _(last_response.status).must_equal 403
      _(res[:error_type]).must_equal 'invalid_auth'
    end

    it 'creates a draft work owned by the account' do
      create_site
      auth!
      slug = "my-work-#{SecureRandom.hex(4)}"
      post '/api/works', slug: slug, title: 'My Work'

      _(last_response.status).must_equal 200
      work = res[:work]
      _(work[:slug]).must_equal slug
      _(work[:title]).must_equal 'My Work'
      _(work[:published]).must_equal false
      _(work[:url]).must_be_nil

      site = Site[username: slug]
      _(site).wont_be_nil
      _(site.parent_site_id).must_equal @site.id
      _(site.is_work).must_equal true
      _(site.is_published).must_equal false
    end

    it 'rejects duplicate slugs' do
      create_site
      auth!
      slug = "my-work-#{SecureRandom.hex(4)}"
      post '/api/works', slug: slug
      _(last_response.status).must_equal 200
      post '/api/works', slug: slug
      _(last_response.status).must_equal 409
      _(res[:error_type]).must_equal 'slug_taken'
    end

    it 'lists only works owned by the account' do
      create_site
      auth!
      slug = "my-work-#{SecureRandom.hex(4)}"
      post '/api/works', slug: slug

      other = Fabricate.attributes_for :site
      Site.create other.merge(updated_at: Time.now, site_updated_at: Time.now)

      get '/api/works'
      _(last_response.status).must_equal 200
      _(res[:works].length).must_equal 1
      _(res[:works].first[:slug]).must_equal slug
    end
  end

  describe 'publish' do
    before do
      create_site
      auth!
      @slug = "work-#{SecureRandom.hex(4)}"
      post '/api/works', slug: @slug
      @work = Site[username: @slug]
    end

    it 'refuses without index.html' do
      FileUtils.rm(@work.files_path('index.html'))

      post "/api/works/#{@slug}/publish"
      _(last_response.status).must_equal 400
      _(res[:error_type]).must_equal 'missing_index'
    end

    it 'publishes and serves the work' do
      upload @work, 'index.html' => '<html><body>hello</body></html>'

      post "/api/works/#{@slug}/publish"
      _(last_response.status).must_equal 200
      _(res[:work][:published]).must_equal true
      _(res[:url]).must_match %r{/w/#{@slug}/$}

      get "/w/#{@slug}/"
      _(last_response.status).must_equal 200
      _(last_response.body).must_include 'hello'
      _(last_response.content_type).must_include 'text/html'
    end

    it 'does not serve unpublished works' do
      upload @work, 'index.html' => 'secret'

      get "/w/#{@slug}/"
      _(last_response.status).must_equal 404
    end

    it 'serves nested assets with their content type' do
      upload @work,
             'index.html' => 'root',
             'assets/app.css' => 'body{}'

      post "/api/works/#{@slug}/publish"

      get "/w/#{@slug}/assets/app.css"
      _(last_response.status).must_equal 200
      _(last_response.body).must_equal 'body{}'
      _(last_response.content_type).must_include 'text/css'
    end

    it 'does not serve files outside the work directory' do
      upload @work, 'index.html' => 'root'
      post "/api/works/#{@slug}/publish"

      get "/w/#{@slug}/%2e%2e/config.yml"
      _(last_response.status).must_equal 404
    end

    it 'hides a work after unpublishing' do
      upload @work, 'index.html' => 'root'
      post "/api/works/#{@slug}/publish"
      post "/api/works/#{@slug}/unpublish"
      _(last_response.status).must_equal 200

      get "/w/#{@slug}/"
      _(last_response.status).must_equal 404
    end
  end

  describe 'works page' do
    it 'lists published works only' do
      create_site
      auth!
      published_slug = "published-#{SecureRandom.hex(4)}"
      draft_slug = "draft-#{SecureRandom.hex(4)}"

      post '/api/works', slug: published_slug
      published = Site[username: published_slug]
      upload published, 'index.html' => 'hello'
      post "/api/works/#{published_slug}/publish"

      post '/api/works', slug: draft_slug

      get '/works'
      _(last_response.status).must_equal 200
      _(last_response.body).must_include published_slug
      _(last_response.body).wont_include draft_slug
    end
  end
end
