# frozen_string_literal: true
# Use the project CLI; never import or change the official POPO skill.
project = File.expand_path('../../../..', __dir__)
unless ARGV.any? { |value| value == '--host' || value.start_with?('--host=') }
  ARGV.concat(['--host', ENV.fetch('WORK_HOST', 'http://127.0.0.1:9292')])
end
unless ARGV.any? { |value| value == '--project-dir' || value.start_with?('--project-dir=') }
  ARGV.concat(['--project-dir', project])
end
load File.join(project, 'bin', 'work')
WorkCLI.run(ARGV)
