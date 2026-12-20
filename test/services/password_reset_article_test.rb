require "test_helper"
require_relative "../../db/data/password_reset_article"

class PasswordResetArticleTest < ActiveSupport::TestCase
  test "publishes the illustrated article once and preserves subsequent edits and drafts" do
    internal = HowTo.create!(content: { "title" => PasswordResetArticle::TITLE, "permissions" => [ "Trip admin" ] })
    article = PasswordResetArticle.install!
    assert_equal article, HowTo.published_public.sole
    assert_equal HowTo::AUDIENCES, article.content.fetch("permissions")
    steps = article.content.fetch("steps")
    assert_equal 5, steps.size
    assert_includes steps.first.fetch("text"), "/session/new"
    assert_includes steps.third.fetch("text"), "/password_resets/new"
    assert_equal 3, article.images.count
    assert_equal article.images.ids.sort, steps.pluck("image_id").compact.sort
    assert_not internal.reload.public_guide?
    article.update!(published: false, content: article.content.merge("permissions" => [ "Member" ]))
    assert_no_difference [ "HowTo.count", "HowToImage.count" ] do
      assert_equal article, PasswordResetArticle.install!
    end
    assert_not article.reload.published?
    assert_equal [ "Member" ], article.content.fetch("permissions")
  end
end
