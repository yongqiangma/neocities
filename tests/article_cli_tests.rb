# frozen_string_literal: true
require 'minitest/autorun'
require 'tmpdir'
require 'stringio'
require 'ostruct'
load File.expand_path('../bin/work', __dir__)

class ArticleCLITest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir('neocities-article-test-')
    @source = File.join(@directory, 'article.md')
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def write_article(text)
    File.write(@source, text)
    @source
  end

  def test_renders_front_matter_gfm_table_code_and_relative_assets
    File.write(File.join(@directory, 'cover.svg'), '<svg xmlns="http://www.w3.org/2000/svg"></svg>')
    File.write(File.join(@directory, 'notes.txt'), 'an attachment')
    package = WorkCLI::Article.render(write_article(<<~MD))
      ---
      title: 文章标题
      description: 简介
      tags: [文章, 发布]
      author: Demo Author
      date: 2026-12-04
      ---
      # 文章标题

      ![封面](cover.svg)
      [附件](notes.txt)

      | 功能 | 状态 |
      | --- | --- |
      | 发布 | 完成 |

      ```ruby
      puts "hello"
      ```
    MD
    html = package[:files].to_h.fetch('index.html')
    assert_includes html.force_encoding('UTF-8'), '文章标题'
    assert_includes html, '<table>'
    assert_includes html, 'language-ruby'
    assert_equal 4, package[:files].length
    assert_equal '文章, 发布', package[:metadata]['tags']
    assert package[:files].any? { |name, bytes| name.end_with?('.txt') && bytes == 'an attachment' }
    refute_includes html, 'src="cover.svg"'
  end

  def test_sanitizes_scripts_event_handlers_and_javascript_links
    package = WorkCLI::Article.render(write_article(<<~MD))
      # 安全文章
      <script>alert('unsafe')</script>
      <img src="https://example.com/image.png" onerror="steal()">
      <a href="javascript:steal()">unsafe link</a>
    MD
    html = package[:files].to_h.fetch('index.html')
    refute_includes html, '<script'
    refute_includes html, 'onerror'
    refute_includes html, 'javascript:'
    assert_equal 2, package[:files].length
  end

  def test_only_packs_referenced_files_and_rejects_sensitive_references
    File.write(File.join(@directory, '.env'), 'not-a-real-secret')
    package = WorkCLI::Article.render(write_article("# 文章\n普通内容"))
    assert_equal ['index.html', 'assets/article.css'], package[:files].map(&:first)
    write_article("# 文章\n[配置](.env)")
    assert_raises(WorkCLI::Error) { WorkCLI::Article.render(@source) }
  end

  def test_rejects_traversal_missing_assets_and_symbolic_links
    write_article("# 文章\n![图片](../outside.png)")
    assert_raises(WorkCLI::Error) { WorkCLI::Article.render(@source) }
    write_article("# 文章\n![图片](missing.png)")
    assert_raises(WorkCLI::Error) { WorkCLI::Article.render(@source) }
    File.symlink(@source, File.join(@directory, 'linked.txt'))
    write_article("# 文章\n[附件](linked.txt)")
    assert_raises(WorkCLI::Error) { WorkCLI::Article.render(@source) }
  end

  def test_rejects_unsafe_front_matter_and_metadata_values
    write_article("---\ntitle: !ruby/object:Object {}\n---\n# article\n")
    assert_raises(WorkCLI::Error) { WorkCLI::Article.render(@source) }
    write_article("---\nvisibility: invalid\n---\n# article\n")
    assert_raises(WorkCLI::Error) { WorkCLI::Article.render(@source) }
    write_article("---\npassword: prohibited\n---\n# article\n")
    assert_raises(WorkCLI::Error) { WorkCLI::Article.render(@source) }
  end

  def test_rejects_popo_hosts_credentials_and_remote_plaintext_targets
    %w[https://home.popo.baidu-int.com https://apigo.baidu-int.com/popo/popo https://demo.popo.baidu.com http://example.com].each do |host|
      assert_raises(WorkCLI::Error) { WorkCLI::Safety.host(host) }
    end
    assert_raises(WorkCLI::Error) { WorkCLI::Safety.host('https://user:password@example.com') }
    assert_equal 'http://127.0.0.1:9292', WorkCLI::Safety.host('http://127.0.0.1:9292/')
    assert_equal 'https://my-neocities.example.com', WorkCLI::Safety.host('https://my-neocities.example.com')
  end

  def test_directory_publisher_refuses_hidden_files_instead_of_uploading_them
    File.write(File.join(@directory, 'index.html'), '<h1>safe</h1>')
    File.write(File.join(@directory, '.env'), 'example-only')
    assert_raises(WorkCLI::Error) { WorkCLI::Safety.scan_directory(@directory) }
  end

  def test_publication_record_is_origin_scoped_atomic_and_contains_no_credentials
    state = WorkCLI::PublicationState.new(@directory)
    record = {'origin' => 'http://127.0.0.1:9292', 'slug' => 'my-article', 'source' => @source,
              'owner' => 'demo', 'version' => 1, 'kind' => 'article', 'title' => 'Article'}
    state.write(record)
    assert_equal record, state.for_source(record['origin'], @source)
    assert_nil state.for_source('https://another.example.com', @source)
    assert_equal 0600, File.stat(File.join(@directory, '.neocities.json')).mode & 0777
    record['version'] = 2
    state.write(record)
    assert_equal 1, state.load['deployments'].length
    refute_match(/password|api_key|WORK_PASS|Authorization/, File.read(File.join(@directory, '.neocities.json')))
  end

  def test_article_dry_run_needs_no_credentials_and_writes_no_files
    write_article("# Hello Article\nContent")
    output = StringIO.new
    original = $stdout
    begin
      $stdout = output
      WorkCLI.run(['article', @source, '--slug', 'test-article', '--host', 'http://127.0.0.1:9292',
                   '--project-dir', @directory, '--dry-run'])
    ensure
      $stdout = original
    end
    plan = JSON.parse(output.string)
    assert_equal true, plan['dry_run']
    assert_equal 'private', plan['visibility']
    assert_equal ['index.html', 'assets/article.css'], plan['files']
    refute File.exist?(File.join(@directory, '.neocities.json'))
  end

  def test_recorded_article_keeps_live_visibility_even_if_front_matter_changes
    write_article("---\nvisibility: public\n---\n# Article\nContent")
    state = WorkCLI::PublicationState.new(@directory)
    state.write('origin' => 'http://127.0.0.1:9292', 'slug' => 'old-article', 'source' => @source, 'version' => 1)
    output = StringIO.new
    original = $stdout
    begin
      $stdout = output
      WorkCLI.run(['article', @source, '--host', 'http://127.0.0.1:9292', '--project-dir', @directory, '--dry-run'])
    ensure
      $stdout = original
    end
    plan = JSON.parse(output.string)
    assert_equal 'old-article', plan['slug']
    assert_equal 'preserve', plan['visibility']
  end

  def test_explicit_slug_selects_one_of_multiple_records_for_the_same_source
    write_article("# Article\nContent")
    state = WorkCLI::PublicationState.new(@directory)
    %w[first-copy second-copy].each do |slug|
      state.write('origin' => 'http://127.0.0.1:9292', 'slug' => slug, 'source' => @source, 'version' => 1)
    end
    output = StringIO.new
    original = $stdout
    begin
      $stdout = output
      WorkCLI.run(['article', @source, '--slug', 'second-copy', '--host', 'http://127.0.0.1:9292',
                   '--project-dir', @directory, '--dry-run'])
    ensure
      $stdout = original
    end
    assert_equal 'second-copy', JSON.parse(output.string)['slug']
  end

  def test_dry_run_cannot_accidentally_execute_other_commands
    original = $stderr
    $stderr = StringIO.new
    error = assert_raises(SystemExit) do
      WorkCLI.run(['create', 'must-not-create', '--dry-run', '--host', 'http://127.0.0.1:9292'])
    end
    assert_equal 1, error.status
  ensure
    $stderr = original
  end

  def test_render_does_not_require_or_read_publication_state
    write_article("# Local Preview\nContent")
    File.write(File.join(@directory, '.neocities.json'), '{corrupt')
    destination = File.join(@directory, 'preview')
    original = $stdout
    $stdout = StringIO.new
    WorkCLI.run(['render', @source, '--output', destination, '--project-dir', @directory])
    assert File.file?(File.join(destination, 'index.html'))
    assert_equal '{corrupt', File.read(File.join(@directory, '.neocities.json'))
  ensure
    $stdout = original
  end
end
