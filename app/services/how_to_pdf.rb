require_relative "../../config/canonical_app_host"

class HowToPdf
  INK = "203932"
  GREEN = "18584A"
  MUTED = "536C62"
  BODY = { size: 12, leading: 4 }.freeze
  STYLES = { "strong" => :bold, "em" => :italic, "del" => :strikethrough }.freeze

  def initialize(article, mobile: false)
    @article = article
    @content = mobile ? article.content.merge("steps" => article.content.fetch("mobile_steps")) : article.content
    @helpers = ApplicationController.helpers
    @title = @helpers.how_to_plain(@content.fetch("title"))
    @title += mobile ? " (Mobile)" : " (Desktop)" if article.mobile_version?
  end

  def filename
    slug = @title.parameterize.first(90).delete_suffix("-").presence || "how-to-#{@article.id}"
    "#{slug}#{'-draft' unless @article.published?}.pdf"
  end

  def render
    @pdf = Prawn::Document.new(page_size: "LETTER", margin: [ 68, 48, 58, 48 ],
      info: { Title: @title, Author: "Cragmont Climbing Club" })
    @pdf.fill_color INK
    @pdf.text printable(@title), size: 25, style: :bold
    @pdf.move_down 10
    draw_audience
    @content.fetch("steps").each_with_index { |step, index| draw_step(step, index + 1) }
    draw_header_and_footer
    @pdf.render
  end

  private

  def draw_audience
    selected = Array(@content["permissions"])
    @pdf.start_new_page if @pdf.cursor < 95
    if @article.public_guide?
      @pdf.text "Applies to", size: 12, style: :bold
    else
      @pdf.text "Permissions needed", size: 12, style: :bold
      @pdf.move_down 5
      @pdf.text "You’ll need at least one of these permissions to do the work on the page.", size: 10, color: MUTED
    end
    @pdf.move_down 9
    x = 0
    @article.role_options.each do |label|
      width = 18 + @pdf.width_of(label, size: 12)
      if x + width > @pdf.bounds.width
        @pdf.move_down 22
        x = 0
      end
      draw_checkbox(x, @pdf.cursor, selected.include?(label))
      @pdf.text_box label, at: [ x + 18, @pdf.cursor ], size: 12, height: 16
      x += width + 22
    end
    @pdf.move_down 15
  end

  def draw_checkbox(x, y, checked)
    @pdf.save_graphics_state do
      @pdf.stroke_color "82948D"
      @pdf.fill_color checked ? "62766F" : "FFFFFF"
      @pdf.fill_and_stroke_rounded_rectangle [ x, y ], 12, 12, 2
      if checked
        @pdf.stroke_color "FFFFFF"
        @pdf.line_width 1.6
        @pdf.stroke do
          @pdf.move_to [ x + 2.5, y - 6 ]
          @pdf.line_to [ x + 5, y - 9 ]
          @pdf.line_to [ x + 10, y - 3 ]
        end
      end
    end
  end

  def draw_step(step, number)
    html = Nokogiri::HTML5.fragment(@helpers.how_to_prose(step.fetch("text")))
    runs = fragments(html)
    runs.pop while runs.last && runs.last[:text].blank?
    png = @article.image_bytes(step["image_id"]) if step["image_id"]
    width, height = image_size(png) if png
    # Start the first instructions under the title, even for an illustrated step.
    # Keep later steps together when they fit on a fresh page.
    if number > 1
      needed = 58 + @pdf.height_of_formatted(runs, **BODY) + (png ? height + 12 : 0)
      @pdf.start_new_page if @pdf.cursor < (needed <= @pdf.bounds.height ? needed : 110)
    end
    @pdf.move_down 18
    @pdf.stroke_color "CBD7D0"
    @pdf.stroke_horizontal_rule
    @pdf.move_down 12
    @pdf.text "Step #{number}", size: 15, style: :bold, color: GREEN
    @pdf.move_down 6
    @pdf.formatted_text runs, **BODY
    return unless png

    # Scale down modestly to avoid a page break, but keep larger captures readable.
    available = @pdf.cursor - 13
    if available < height * 0.75
      @pdf.start_new_page
      @pdf.text "Step #{number} continued", size: 12, style: :bold, color: GREEN
    elsif available < height
      width *= available / height
      height = available
    end
    @pdf.move_down 12
    @pdf.image StringIO.new(png), width: width, height: height, position: :center
  end

  def image_size(png)
    width, height = png.byteslice(16, 8).unpack("NN")
    scale = [ @pdf.bounds.width / width.to_f, 400.0 / height, 0.60 ].min
    [ width * scale, height * scale ]
  end

  def fragments(node, format = {})
    if node.text?
      return [] if node.text.strip.empty? && node.text.include?("\n")
      text = node.previous_sibling&.name == "br" ? node.text.delete_prefix("\n") : node.text
      return [ { text: printable(text) }.merge(format) ]
    end
    return [ { text: "\n" } ] if node.name == "br"

    case node.name
    when *STYLES.keys
      format = format.merge(styles: Array(format[:styles]) | [ STYLES.fetch(node.name) ])
    when "h3", "h4", "h5", "h6", "th"
      format = format.merge(styles: [ :bold ])
    when "code"
      format = format.merge(font: "Courier", size: 11)
    when "a"
      href = node["href"].to_s
      href = "https://#{CanonicalAppHost::WWW_PUBLIC_DOMAIN}#{href}" if href.start_with?("/")
      format = format.merge(link: href, color: GREEN, styles: Array(format[:styles]) | [ :underline ]) if @helpers.safe_external_url(href)
    end

    runs = node.children.flat_map { |child| fragments(child, format) }
    case node.name
    when "li"
      list = node.parent
      first = (list["start"] || "1").to_i
      prefix = list.name == "ol" ? "#{first + node.xpath('preceding-sibling::li').size}. " : "•  "
      runs.unshift(text: prefix)
      runs << { text: "\n" } unless runs.last[:text].end_with?("\n")
    when "p", "tr", "h3", "h4", "h5", "h6", "pre"
      runs << { text: "\n" }
    when "td", "th"
      runs << { text: "   |   ", color: MUTED } if node.next_element
    when "hr"
      runs << { text: "—" }
    end
    runs
  end

  def printable(text)
    text.gsub("→", "->").gsub("←", "<-").encode("Windows-1252", undef: :replace).encode("UTF-8")
  end

  def draw_header_and_footer
    section = @article.public_guide? ? "Public How-To" : "Admin How-To"
    section += "  /  DRAFT" unless @article.published?
    @pdf.repeat(:all) do
      @pdf.text_box "CRAGMONT CLIMBING CLUB", at: [ 0, @pdf.bounds.height + 34 ], size: 10, style: :bold, color: GREEN
      @pdf.text_box section, at: [ 0, @pdf.bounds.height + 34 ], align: :right, size: 10, color: MUTED
      @pdf.text_box CanonicalAppHost::WWW_PUBLIC_DOMAIN, at: [ 0, -18 ], height: 16, size: 9, color: MUTED
    end
    @pdf.number_pages "Page <page> of <total>", at: [ 0, -18 ], align: :right, size: 9, color: MUTED
  end
end
