# frozen_string_literal: true
require 'time'
require 'tempfile'

module WorkCLI
  class PublicationState
    RECORD_FIELDS = %w[origin slug source kind title owner version content_sha256 updated_at].freeze
    def initialize(project_dir)
      @root = File.realpath(project_dir)
      @path = File.join(@root, '.neocities.json')
    rescue Errno::ENOENT
      raise Error, 'Project directory does not exist.'
    end

    def load
      return {'version' => 1, 'deployments' => []} unless File.exist?(@path)
      raise Error, 'Publication record cannot be a symlink.' if File.symlink?(@path)
      state = JSON.parse(File.read(@path))
      valid = state.is_a?(Hash) && state['version'] == 1 && state['deployments'].is_a?(Array) &&
              state['deployments'].all? do |item|
                item.is_a?(Hash) && item['origin'].is_a?(String) && item['slug'].is_a?(String) &&
                  (item.keys - RECORD_FIELDS).empty?
              end
      raise Error, 'Invalid .neocities.json; preserve it and repair it before publishing.' unless valid
      state
    rescue JSON::ParserError
      raise Error, 'Invalid .neocities.json; preserve it and repair it before publishing.'
    end

    def for_source(origin, source)
      matches = load['deployments'].select { |record| record['origin'] == origin && record['source'] == source }
      raise Error, 'Multiple recorded works match this input; select one with --slug.' if matches.length > 1
      matches.first
    end

    def for_slug(origin, slug)
      load['deployments'].find { |record| record['origin'] == origin && record['slug'] == slug }
    end

    def write(record)
      raise Error, 'Publication record includes unsupported fields.' unless (record.keys - RECORD_FIELDS).empty?
      state = load
      state['deployments'].reject! { |item| item['origin'] == record['origin'] && item['slug'] == record['slug'] }
      state['deployments'] << record
      Tempfile.create(['.neocities-state-', '.tmp'], @root) do |file|
        file.chmod(0600)
        file.write(JSON.pretty_generate(state) + "\n")
        file.flush
        file.fsync
        File.rename(file.path, @path)
      end
    end
  end
end
