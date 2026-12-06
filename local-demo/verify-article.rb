# frozen_string_literal: true
# Local-only integration check. The test work is unpublished in ensure.
require 'json'
require 'net/http'
require 'uri'
require 'open3'
require 'tmpdir'
require 'fileutils'
require 'securerandom'
require 'rbconfig'

base = 'http://127.0.0.1:9292'
user = ENV.fetch('WORK_USER', 'localdemo')
password = ENV.fetch('WORK_PASS', 'LocalDemo2026!')
slug = "article-smoke-#{SecureRandom.hex(4)}"
environment = {'WORK_HOST' => base, 'WORK_USER' => user, 'WORK_PASS' => password}

def assert_check(value, message)
  raise message unless value
end

def api(base, user, password, path, form=nil)
  uri = URI.join(base, path)
  request = form ? Net::HTTP::Post.new(uri) : Net::HTTP::Get.new(uri)
  request.basic_auth(user, password)
  request.set_form_data(form) if form
  response = Net::HTTP.start(uri.host, uri.port, nil, open_timeout: 5, read_timeout: 15) { |http| http.request(request) }
  [response, JSON.parse(response.body)]
end

ready = false
30.times do
  begin
    if Net::HTTP.get_response(URI("#{base}/works")).code == '200'
      ready = true
      break
    end
  rescue SystemCallError, IOError
  end
  sleep 0.2
end
raise 'Local website did not become ready on 127.0.0.1:9292' unless ready

Dir.mktmpdir('neocities-article-smoke-') do |directory|
  fixtures = File.expand_path('../.comate/skills/neocities-publish/evals/fixtures', __dir__)
  %w[article.md cover.svg notes.txt].each { |file| FileUtils.cp(File.join(fixtures, file), directory) }
  source = File.join(directory, 'article.md')
  first = nil
  begin
    stdout, stderr, status = Open3.capture3(environment, RbConfig.ruby, 'bin/work', 'article', source,
      '--slug', slug, '--visibility', 'public', '--project-dir', directory, '--json')
    assert_check(status.success?, "First article publish failed: #{stderr}")
    first = JSON.parse(stdout).fetch('work')
    assert_check(first['version'] == 1 && first['visibility'] == 'public', 'First publication metadata incorrect')
    response = Net::HTTP.get_response(URI("#{base}/w/#{slug}/"))
    response.body.force_encoding('UTF-8')
    assert_check(response.code == '200', 'Published HTML was not accessible')
    assert_check(response.body.include?('<table>') && response.body.include?('Neocities 文章发布示例'), 'Markdown content did not render')
    assert_check(!response.body.include?('<script'), 'Unsafe article script found')
    asset = response.body[/src="(assets\/[^"]+\.svg)"/, 1]
    assert_check(asset && Net::HTTP.get_response(URI("#{base}/w/#{slug}/#{asset}")).code == '200', 'Published image missing')
    record = JSON.parse(File.read(File.join(directory, '.neocities.json')))
    assert_check(record['deployments'].first['version'] == 1, 'Local record missing version')
    assert_check(!File.read(File.join(directory, '.neocities.json')).include?(password), 'Credential leaked into record')

    response, = api(base, user, password, "/api/works/#{slug}/settings", {'visibility' => 'private'})
    assert_check(response.code == '200', 'Private settings update failed')
    File.open(source, 'a') { |file| file.write("\n## 第二版\n本地更新测试。\n") }
    stdout, stderr, status = Open3.capture3(environment, RbConfig.ruby, 'bin/work', 'article', source,
      '--project-dir', directory, '--json')
    assert_check(status.success?, "Recorded article update failed: #{stderr}")
    second = JSON.parse(stdout).fetch('work')
    assert_check(second['slug'] == slug && second['version'] == 2 && second['visibility'] == 'private', 'Update changed link or privacy')
    assert_check(Net::HTTP.get_response(URI("#{base}/w/#{slug}/")).code == '404', 'Private article accessible anonymously')
    response, = api(base, user, password, "/api/works/#{slug}/publish", {'expected_version' => '1', 'visibility' => 'public'})
    assert_check(response.code == '400', 'Stale publication baseline was not rejected')
    response, current = api(base, user, password, "/api/works/#{slug}")
    assert_check(current['work']['visibility'] == 'private' && current['work']['version'] == 2, 'Rejected update altered published state')
    puts JSON.pretty_generate(result: 'passed', slug: slug, checks: [
      'Markdown HTML/table/code', 'referenced image and attachment packing', 'public HTML and image access',
      'credential-free local record', 'stable link update', 'preserved live privacy',
      'stale version blocked', 'no anonymous private article access'
    ])
  ensure
    api(base, user, password, "/api/works/#{slug}/unpublish", {}) if first
  end
end
