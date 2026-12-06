# frozen_string_literal: true
require 'erb'
require 'cgi'
require 'yaml'
require 'date'
require_relative '../work_content'

module WorkCLI
  module Article
    ALLOWED_METADATA = %w[title description tags visibility author date slug].freeze
    module_function

    def render(path, overrides={})
      require 'kramdown'
      require 'kramdown-parser-gfm'
      require 'nokogiri'
      require 'sanitize'
      source = File.expand_path(path)
      raise Error, 'Article input must be an existing .md or .markdown file.' unless
        File.file?(source) && %w[.md .markdown].include?(File.extname(source).downcase)
      raise Error, 'Article input cannot be a symlink or hidden file.' if File.symlink?(source) || Safety.forbidden_file?(File.basename(source))
      text = File.read(source, encoding: 'UTF-8')
      raise Error, 'Article must be valid UTF-8 and at most 2 MB.' unless text.valid_encoding? && text.bytesize <= 2_000_000
      Safety.check_content!(text)
      frontmatter, markdown = split_frontmatter(text)
      metadata = frontmatter.merge(overrides.reject { |_, value| value.nil? }.transform_keys(&:to_s))
      document = Kramdown::Document.new(markdown, input: 'GFM', syntax_highlighter: nil, auto_ids: true)
      # Raw HTML can carry scripts or unsafe URLs; sanitize before discovering
      # references so only resources the reader will actually use get packed.
      config = Sanitize::Config.merge(Sanitize::Config::RELAXED,
        attributes: {'all' => ['class', 'id'], 'a' => ['href', 'title'], 'img' => ['src', 'alt', 'title'],
                     'code' => ['class'], 'th' => ['align'], 'td' => ['align']},
        protocols: {'a' => {'href' => ['http', 'https', 'mailto', :relative]},
                    'img' => {'src' => ['http', 'https', :relative]}})
      html = Nokogiri::HTML.fragment(Sanitize.fragment(document.to_html, config))
      first_heading = html.at_css('h1')
      title = metadata['title'] || first_heading&.text || File.basename(source, File.extname(source))
      raise Error, 'Article title must contain 1–100 characters.' unless title.is_a?(String) && title.strip.length.between?(1, 100)
      metadata['title'] = title.strip
      metadata['description'] ||= html.text.gsub(/\s+/, ' ').strip[0, 200]
      raise Error, 'Article description must be text (max 500 characters).' unless metadata['description'].is_a?(String) && metadata['description'].length <= 500
      metadata['tags'] = normalize_tags(metadata['tags']) if metadata.key?('tags')
      if metadata['visibility'] && !%w[private specified internal public].include?(metadata['visibility'])
        raise Error, 'Article visibility must be private, specified, internal or public.'
      end
      metadata['author'] = metadata['author'].to_s[0, 100] if metadata.key?('author')
      metadata['date'] = metadata['date'].to_s[0, 40] if metadata.key?('date')
      if metadata['slug'] && !metadata['slug'].is_a?(String)
        raise Error, 'Front matter slug must be text.'
      end
      # Body already contains its heading; avoid printing it twice in the template.
      first_heading.remove if first_heading && first_heading.text.strip == metadata['title']
      assets = {}
      html.css('img[src], a[href]').each do |node|
        attribute = node.name == 'img' ? 'src' : 'href'
        reference = node[attribute]
        next if reference.nil? || reference.empty? || reference.start_with?('#')
        next if node.name == 'a' && reference.start_with?('/') && !reference.start_with?('//')
        uri = URI.parse(reference)
        if uri.scheme || uri.host || reference.start_with?('//')
          next # External resources remain links; never fetch them during build.
        end
        relative = URI::DEFAULT_PARSER.unescape(uri.path.to_s).sub(%r{\A\./}, '')
        next if relative.empty?
        resolved = Safety.source_file(File.dirname(source), relative)
        ext = File.extname(relative).downcase
        allowed = ASSET_EXTENSIONS.include?(ext)
        raise Error, "Unsupported article attachment type: #{ext}" unless allowed
        raise Error, 'Article attachment exceeds 100 MB.' if File.size(resolved) > 100_000_000
        bytes = File.binread(resolved)
        Safety.check_content!(bytes)
        # Canonical safe filenames avoid collisions with index.html or styles.
        destination = "assets/#{Digest::SHA256.hexdigest(relative)[0, 16]}#{ext}"
        assets[destination] = bytes
        raise Error, 'Article resources exceed 100 MB.' if assets.values.sum(&:bytesize) > 100_000_000
        node[attribute] = destination + (uri.query ? "?#{uri.query}" : '') + (uri.fragment ? "##{uri.fragment}" : '')
      end
      content = html.to_html
      template = File.read(File.expand_path('../../templates/article.html.erb', __dir__), encoding: 'UTF-8')
      article = ERB.new(template).result(binding)
      css = File.binread(File.expand_path('../../templates/article.css', __dir__))
      files = [['index.html', article.b], ['assets/article.css', css]] + assets.to_a
      raise Error, 'Article package exceeds 100 MB.' if files.sum { |_, bytes| bytes.bytesize } > 100_000_000
      {source: source, metadata: metadata, files: files, digest: digest(files)}
    rescue LoadError
      raise Error, 'Article rendering dependencies are missing. Run bundle install or rebuild the Docker web image.'
    rescue Psych::Exception, URI::InvalidURIError => error
      raise Error, "Invalid article metadata or resource link (#{error.class})."
    end

    ASSET_EXTENSIONS = %w[.png .jpg .jpeg .gif .svg .webp .ico .pdf .txt .csv .json .zip .mp3 .mp4 .woff .woff2].freeze

    def split_frontmatter(text)
      return [{}, text] unless text.start_with?("---\n", "---\r\n")
      match = text.match(/\A---\r?\n(.*?)\r?\n---\r?\n(.*)\z/m)
      raise Error, 'Front matter must end with a --- line.' unless match
      values = YAML.safe_load(match[1], permitted_classes: [Date], aliases: false) || {}
      raise Error, 'Front matter must be a mapping.' unless values.is_a?(Hash) && values.keys.all? { |key| key.is_a?(String) }
      unknown = values.keys - ALLOWED_METADATA
      raise Error, "Unsupported front matter fields: #{unknown.join(', ')}" unless unknown.empty?
      [values, match[2]]
    end

    def normalize_tags(value)
      values = value.is_a?(Array) ? value : value.to_s.split(/[,，]/)
      raise Error, 'Tags must contain text only.' unless values.all? { |tag| tag.is_a?(String) }
      list = values.map(&:strip).reject(&:empty?).uniq
      raise Error, 'At most 8 tags of 24 characters each are supported.' if list.length > 8 || list.any? { |tag| tag.length > 24 }
      list.join(', ')
    end

    def digest(files)
      WorkContent.digest(files.map { |path, bytes| [path, Digest::SHA256.hexdigest(bytes)] })
    end

    def h(value)
      CGI.escapeHTML(value.to_s)
    end
  end
end
