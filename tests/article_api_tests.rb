# frozen_string_literal: true
require_relative './environment'
require 'rack/test'
ENV['CI'] = 'true'

describe 'article publishing metadata APIs' do
  include Rack::Test::Methods
  def app
    Sinatra::Application
  end

  before do
    owner = Site.create(Fabricate.attributes_for(:site).merge(updated_at: Time.now, site_updated_at: Time.now))
    basic_authorize owner.username, 'abcde'
    @slug = "article-#{SecureRandom.hex(5)}"
    post '/api/works', slug: @slug, title: 'Article', description: 'Summary', tags: '文章, CLI', visibility: 'private'
    @work = Site[username: @slug]
  end

  it 'creates a draft with requested metadata and validates before creation' do
    _(@work.work_visibility).must_equal 'private'
    _(@work.work_description).must_equal 'Summary'
    _(WorkPublication.tags(@work)).must_equal ['文章', 'CLI']
    slug = "invalid-#{SecureRandom.hex(4)}"
    post '/api/works', slug: slug, visibility: 'bad'
    _(last_response.status).must_equal 400
    _(Site[username: slug]).must_be_nil
  end

  it 'updates only supplied metadata without publishing' do
    post "/api/works/#{@slug}/settings", description: 'Changed'
    _(last_response.status).must_equal 200
    _(@work.refresh.work_visibility).must_equal 'private'
    _(@work.work_description).must_equal 'Changed'
    _(@work.is_published).must_equal false
  end

  it 'changes metadata atomically with publishing and preserves omitted audience' do
    post "/api/works/#{@slug}/publish", title: 'First', expected_version: '0'
    _(last_response.status).must_equal 200
    _(@work.refresh.title).must_equal 'First'
    _(@work.work_visibility).must_equal 'private'
    post "/api/works/#{@slug}/publish", description: 'Second', expected_version: '1'
    _(last_response.status).must_equal 200
    _(@work.refresh.work_description).must_equal 'Second'
    _(@work.work_visibility).must_equal 'private'
    _(WorkPublication.version(@work).number).must_equal 2
  end

  it 'rejects a stale version without widening visibility or publishing' do
    post "/api/works/#{@slug}/publish", expected_version: '0'
    post "/api/works/#{@slug}/publish", expected_version: '0', visibility: 'public', title: 'Must not apply'
    _(last_response.status).must_equal 400
    _(@work.refresh.work_visibility).must_equal 'private'
    _(@work.title).must_equal 'Article'
    _(WorkVersion.where(site_id: @work.id).count).must_equal 1
  end

  it 'requires owner authentication for metadata changes' do
    header 'Authorization', nil
    post "/api/works/#{@slug}/settings", visibility: 'public'
    _(last_response.status).must_equal 403
    _(@work.refresh.work_visibility).must_equal 'private'
  end

  it 'publishes only the provided file manifest, excluding stale assets' do
    File.write(@work.files_path('old.txt'), 'stale attachment')
    post "/api/works/#{@slug}/publish", file_paths: '["index.html"]', expected_version: '0'
    _(last_response.status).must_equal 200
    root = WorkPublication.version_root(@work.refresh)
    _(File.file?(File.join(root, 'index.html'))).must_equal true
    _(File.exist?(File.join(root, 'old.txt'))).must_equal false
    _(File.exist?(File.join(root, 'neocities.png'))).must_equal false
    post "/api/works/#{@slug}/publish", file_paths: '["../config.yml"]'
    _(last_response.status).must_equal 400
    _(WorkVersion.where(site_id: @work.id).count).must_equal 1
    %w[null false 1].each do |manifest|
      post "/api/works/#{@slug}/publish", file_paths: manifest
      _(last_response.status).must_equal 400
      _(WorkVersion.where(site_id: @work.id).count).must_equal 1
    end
  end

  it 'rejects content changed after upload even if the published version is unchanged' do
    expected = WorkContent.digest([['index.html', Digest::SHA256.file(@work.files_path('index.html')).hexdigest]])
    File.write(@work.files_path('index.html'), 'overwritten by another upload')
    post "/api/works/#{@slug}/publish", file_paths: '["index.html"]', expected_version: '0',
                                      content_sha256: expected, visibility: 'public'
    _(last_response.status).must_equal 400
    _(@work.refresh.is_published).must_equal false
    _(@work.work_visibility).must_equal 'private'
    _(WorkVersion.where(site_id: @work.id).count).must_equal 0
    correct = WorkContent.digest([['index.html', Digest::SHA256.file(@work.files_path('index.html')).hexdigest]])
    post "/api/works/#{@slug}/publish", file_paths: '["index.html"]', expected_version: '0', content_sha256: correct
    _(last_response.status).must_equal 200
  end
end
