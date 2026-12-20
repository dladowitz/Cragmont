require_relative "../data/password_reset_article"

class PublishPasswordResetArticle < ActiveRecord::Migration[8.1]
  def up
    PasswordResetArticle.install!
  end

  def down
    # Keep the article and any edits made since publication.
  end
end
