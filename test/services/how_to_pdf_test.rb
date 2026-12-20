require "test_helper"
require_relative "../../db/data/password_reset_article"

class HowToPdfTest < ActiveSupport::TestCase
  test "draws the two audience boxes in order for either or both selections" do
    article = PasswordResetArticle.install!
    [ [ "Member" ], [ "Non-member" ], [ "Member", "Non-member" ] ].each do |selected|
      article.content["permissions"] = selected
      pdf = HowToPdf.new(article).render
      assert_checkboxes pdf, HowTo::AUDIENCES, selected
    end
  end

  test "admin role checkboxes and the start of a tall illustrated step share page one" do
    article = HowTo.new
    roles = [ "Super Admin", "Site Admin", "Trip admin", "Technical admin" ]
    instructions = (1..14).map { |n| "Check campsite #{n}." }.join("\n")
    article.save_content!(title: "Review campsite reservations", permissions: roles, version: 0,
      steps: [ { text: instructions, upload: StringIO.new(file_fixture("how_tos/site.png").binread) } ])
    pdf = HowToPdf.new(article).render
    page_one = pdf.split("endstream", 2).first.gsub(/> -?\d+ </, "")
    assert_checkboxes page_one, HowTo::ROLES, roles
    assert_includes page_one, "Step 1".unpack1("H*")
    assert_includes page_one, "Check campsite 1.".unpack1("H*")
    assert_includes pdf, "/Subtype /Image"
  end

  test "illustrated steps paginate and include screenshots and working website links" do
    article = PasswordResetArticle.install!
    document = HowToPdf.new(article)
    assert_equal "reset-your-password.pdf", document.filename
    pdf = document.render
    assert_equal 2, pdf.scan(%r{/Type /Page\b}).size
    assert_equal 3, pdf.scan(%r{/Subtype /Image\b}).size
    assert_includes pdf, "https://www.cragmontclimbing.com/session/new"
    assert_includes pdf, "https://www.cragmontclimbing.com/password_resets/new"
  end

  test "admin drafts render long formatted instructions without activating unsafe links" do
    article = HowTo.new
    article.save_content!(title: "**Plan** a trip", version: 0, permissions: [ "Trip admin" ],
      steps: [ { text: "## Check\n\n1. **Dates**\n2. *Times*\n\n[Bad](javascript:alert)\n\n" + ("Check the route. " * 800) } ])
    document = HowToPdf.new(article)
    assert_equal "plan-a-trip-draft.pdf", document.filename
    pdf = document.render
    assert_operator pdf.scan(%r{/Type /Page\b}).size, :>, 1
    assert_not_includes pdf, "javascript:"
    assert_includes pdf, "/Helvetica-Oblique"
  end

  private

  def assert_checkboxes(pdf, labels, selected)
    # Prawn emits the check mark stroke before each hex-encoded text label.
    labels.each do |label|
      graphics, marker, pdf = pdf.partition("<#{label.unpack1('H*')}>")
      assert_not_empty marker, label
      assert_equal selected.include?(label), graphics.include?("1.6 w"), "Check mark for #{label}"
    end
  end
end
