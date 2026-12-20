module Admin::HowTosHelper
  INLINE_TAGS = %w[strong em del code br].freeze
  BLOCK_TAGS = (INLINE_TAGS + %w[p h3 h4 h5 h6 ul ol li blockquote pre a hr table thead tbody tr th td]).freeze

  def how_to_inline(source)
    text = sanitize(how_to_html(source).strip, tags: INLINE_TAGS, attributes: [])
    text.presence || ERB::Util.html_escape(source.to_s)
  end

  def how_to_plain(source)
    Nokogiri::HTML5.fragment(how_to_inline(source)).text.strip
  end

  def how_to_prose(source, step_level: 3)
    fragment = Nokogiri::HTML5.fragment(how_to_html(source))
    # Nest Markdown headings beneath the step heading.
    fragment.css("h1,h2,h3,h4,h5,h6").each do |heading|
      heading.name = "h#{[ heading.name.last.to_i + step_level, 6 ].min}"
    end
    fragment.css("a").each do |link|
      href = link["href"].to_s
      next if safe_external_url(href) || href.match?(%r{\A(?:/(?![/\\])|#)})
      link.replace(link.children)
    end
    html = sanitize(fragment.to_html, tags: BLOCK_TAGS, attributes: %w[href title start])
    add_external_link_attributes(html, rel: "noopener noreferrer")
  end

  private

  def how_to_html(source)
    Commonmarker.to_html(source.to_s.encode("UTF-8"), options: {
      extension: { header_ids: nil, strikethrough: true, table: true },
      render: { unsafe: false, hardbreaks: true }
    })
  end
end
