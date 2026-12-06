# frozen_string_literal: true
require 'digest'

module WorkContent
  module_function

  # Entries are [relative path, SHA-256 of file bytes]. Shared by client and server.
  def digest(entries)
    Digest::SHA256.hexdigest(entries.sort.map { |path, sha| "#{path}\0#{sha}" }.join("\0"))
  end
end
