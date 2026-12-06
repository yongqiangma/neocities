# frozen_string_literal: true
require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'
require_relative '../local-demo/configure'

class LocalConfigTest < Minitest::Test
  def test_generates_separate_development_and_test_databases_with_random_secrets
    root = File.expand_path('..', __dir__)
    first = LocalDemoConfig.build(root)
    second = LocalDemoConfig.build(root)
    assert_equal 'postgres://neocities:neocities-local-only@db/neocities', first['development']['database']
    assert_equal 'postgres://neocities:neocities-local-only@db/neocities_test', first['test']['database']
    assert_equal 64, Base64.strict_decode64(first['development']['session_secret']).bytesize
    refute_equal first['development']['session_secret'], second['development']['session_secret']
    assert_equal [], first['development']['screenshot_urls']
    refute first.key?('production')
  end

  def test_never_overwrites_an_existing_configuration
    Dir.mktmpdir('work-local-config-') do |root|
      destination = File.join(root, 'config.yml')
      File.write(destination, 'existing user configuration')
      refute LocalDemoConfig.create(root)
      assert_equal 'existing user configuration', File.read(destination)
    end
  end

  def test_creates_owner_only_configuration_once
    Dir.mktmpdir('work-local-config-') do |root|
      FileUtils.cp(File.expand_path('../config.yml.template', __dir__), root)
      assert LocalDemoConfig.create(root)
      destination = File.join(root, 'config.yml')
      assert_equal 0600, File.stat(destination).mode & 0777
      initial = File.read(destination)
      refute LocalDemoConfig.create(root)
      assert_equal initial, File.read(destination)
    end
  end
end
