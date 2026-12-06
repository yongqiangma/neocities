# frozen_string_literal: true
require 'digest'
require 'fileutils'
require 'ipaddr'

module WorkCLI
  module Safety
    module_function

    def host(value)
      uri = URI.parse(value.to_s)
      name = uri.hostname.to_s.downcase.sub(/\.\z/, '')
      forbidden = name == 'apigo.baidu-int.com' || name == 'popo.baidu-int.com' ||
                  name.end_with?('.popo.baidu-int.com', '.popo.baidu.com') || name == 'popo.baidu.com'
      raise Error, 'This publisher targets neocities only; POPO hosts are not allowed.' if forbidden
      raise Error, 'Host must be an HTTP(S) origin without credentials, path, query or fragment.' unless
        %w[http https].include?(uri.scheme) && !name.empty? && !uri.userinfo &&
        ['', '/'].include?(uri.path) && !uri.query && !uri.fragment
      loopback = name == 'localhost' || (IPAddr.new(name).loopback? rescue false)
      raise Error, 'Target host must use a literal hostname or IP address.' unless name.match?(/\A[a-z0-9.:-]+\z/)
      raise Error, 'Non-local publishing requires HTTPS.' if uri.scheme == 'http' && !loopback
      uri.to_s.sub(%r{/\z}, '')
    rescue URI::InvalidURIError
      raise Error, 'Invalid target website.'
    end

    def forbidden_file?(relative)
      parts = relative.tr('\\', '/').split('/')
      parts.any? { |part| part.start_with?('.') || %w[node_modules vendor storage].include?(part) } ||
        File.basename(relative).match?(/\A(?:config\.ya?ml|credentials.*|id_(?:rsa|ed25519)|.*\.(?:pem|key|p12|pfx))\z/i)
    end

    def secret_content?(bytes)
      bytes.match?(/-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----/n) ||
        bytes.match?(/(?:github_pat_[A-Za-z0-9_]{20,}|gh[pousr]_[A-Za-z0-9]{20,}|sk-[A-Za-z0-9]{24,})/n)
    end

    def check_content!(bytes)
      raise Error, 'Credential-like content found. Remove it before publishing; values are not displayed.' if secret_content?(bytes.b)
    end

    def source_file(root, relative)
      raise Error, 'Referenced local asset uses an unsafe or sensitive path.' if relative.empty? ||
        relative.start_with?('/') || relative.include?('\\') || relative.split('/').include?('..') || forbidden_file?(relative)
      cursor = root
      relative.split('/').each do |part|
        cursor = File.join(cursor, part)
        raise Error, 'Symlink assets are not allowed.' if File.symlink?(cursor)
      end
      raise Error, "Referenced asset is missing: #{relative}" unless File.file?(cursor)
      real = File.realpath(cursor)
      raise Error, 'Referenced asset is outside the article directory.' unless real.start_with?(File.realpath(root) + '/')
      real
    end

    def scan_directory(root)
      all = Dir.glob(File.join(root, '**', '*'), File::FNM_DOTMATCH)
      raise Error, 'Directory includes symlinks; provide a clean publishing directory.' if all.any? { |path| File.symlink?(path) }
      regular = all.select { |path| File.file?(path) }
      if regular.any? { |path| forbidden_file?(path.delete_prefix(root + '/')) }
        raise Error, 'Directory includes hidden, credential or private data files. Use a clean output directory.'
      end
      raise Error, 'Publishing package exceeds 100 MB.' if regular.sum { |path| File.size(path) } > 100_000_000
      regular.sort.map do |path|
        bytes = File.binread(path)
        check_content!(bytes)
        [path.delete_prefix(root + '/'), bytes]
      end
    end
  end
end
