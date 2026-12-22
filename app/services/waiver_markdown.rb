class WaiverMarkdown
  TAGS = %w[p h1 h2 h3 h4 h5 h6 strong em br ol ul li blockquote].freeze

  # Early toolbar selections sometimes put the closing emphasis marker on its
  # own line. Keep the paragraph break and all wording when reading those drafts.
  def self.editor_text(source)
    source.to_s.encode("UTF-8").gsub(/^(\*{1,3})([^\s*][^*\r\n]*?)[ \t]*(\r?\n)\1[ \t]*(?=\r?$)/) do
      match = Regexp.last_match
      "#{match[1]}#{match[2]}#{match[1]}#{match[3]}"
    end
  end

  def initialize(source, preview: false)
    @preview = preview
    @source = self.class.editor_text(source)
  end

  def html
    @html ||= begin
      rendered = Commonmarker.to_html(@source, options: {
        extension: { header_ids: nil }, render: { unsafe: false, hardbreaks: true, sourcepos: @preview }
      })
      ApplicationController.helpers.sanitize(rendered, tags: TAGS, attributes: @preview ? %w[start data-sourcepos] : %w[start])
    end
  end

  def text
    fragment.text.strip
  end

  # Keep hard line breaks inside a paragraph. Block breaks are layout hints,
  # never printable newlines that can spill onto a page of their own.
  def pdf_paragraphs
    paragraphs = []
    runs(fragment).slice_after { |run| run.is_a?(Symbol) }.each do |line|
      boundary = line.pop if line.last.is_a?(Symbol)
      if line.any? { |run| run[:text].present? }
        paragraphs << { runs: line, heading: boundary == :heading, compact: boundary == :item }
      elsif boundary == :paragraph && paragraphs.any?
        paragraphs.last[:compact] = false
      end
    end
    paragraphs
  end

  private

  def fragment
    @fragment ||= Nokogiri::HTML5.fragment(html)
  end

  def runs(node, styles = [], size = 11)
    if node.text?
      content = node.text.delete_prefix("\n")
      return content.empty? ? [] : [ { text: content, styles: styles, size: size } ]
    end
    return [ { text: "\n" } ] if node.name == "br"

    case node.name
    when "strong" then styles |= [ :bold ]
    when "em" then styles |= [ :italic ]
    when /^h[1-6]$/
      styles |= [ :bold ]
      size = node.name == "h1" ? 16 : 13
    end
    lines = node.children.flat_map { |child| runs(child, styles, size) }
    case node.name
    when "li"
      list = node.parent
      number = (list["start"] || "1").to_i + node.xpath("preceding-sibling::li").size
      lines.unshift(text: list.name == "ol" ? "#{number}. " : "•  ")
      lines << :item
    when "p" then lines << :paragraph
    when /^h[1-6]$/ then lines << :heading
    when "ol", "ul"
      lines.unshift(:item) if node.parent.name == "li"
      lines << :paragraph
    end
    lines
  end
end
