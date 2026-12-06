# frozen_string_literal: true
require 'yaml'
require 'base64'
require 'securerandom'

module LocalDemoConfig
  module_function

  def build(root)
    configuration = YAML.load_file(File.join(root, 'config.yml.template'))
    %w[development test].each do |environment|
      values = configuration.fetch(environment)
      database = environment == 'test' ? 'neocities_test' : 'neocities'
      values.merge!(
        'database' => "postgres://neocities:neocities-local-only@db/#{database}",
        'database_pool' => environment == 'test' ? 1 : 5,
        'redis_url' => 'redis://redis:6379/0',
        'redis_proxy' => 'redis://redis:6379/1',
        'sidekiq_url' => 'redis://redis:6379/2',
        'session_secret' => Base64.strict_encode64(SecureRandom.random_bytes(64)),
        'proxy_pass' => SecureRandom.hex(32),
        'email_unsubscribe_token' => SecureRandom.hex(32),
        'sidekiq_user' => 'localdemo',
        'sidekiq_pass' => SecureRandom.hex(24),
        'twilio_account_sid' => 'AC00000000000000000000000000000000',
        'twilio_auth_token' => 'local-placeholder',
        'twilio_service_sid' => 'VA00000000000000000000000000000000',
        'logs_path' => '/tmp',
        'screenshot_urls' => [],
        'cache_control_ips' => [],
        'support_email' => 'demo@example.com'
      )
    end
    configuration
  end

  def create(root)
    destination = File.join(root, 'config.yml')
    return false if File.exist?(destination)
    configuration = build(root)
    File.open(destination, File::WRONLY | File::CREAT | File::EXCL, 0600) do |file|
      file.write(YAML.dump(configuration))
    end
    true
  rescue Errno::EEXIST
    false
  end
end

if $PROGRAM_NAME == __FILE__
  root = File.expand_path('..', __dir__)
  if ARGV == ['--check']
    LocalDemoConfig.build(root)
    puts 'Local configuration template is valid; no files were changed.'
  elsif ARGV.empty?
    created = LocalDemoConfig.create(root)
    puts(created ? 'Created development-only config.yml with random local secrets.' :
                   'Existing config.yml preserved; no changes made.')
  else
    abort 'Usage: ruby local-demo/configure.rb [--check]'
  end
end
