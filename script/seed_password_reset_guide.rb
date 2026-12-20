# Run with bin/rails runner script/seed_password_reset_guide.rb after db:migrate.
abort "Local development only" unless Rails.env.development? && ActiveRecord::Base.connection.current_database == "cragmont_development"

require_relative "../db/data/password_reset_article"

article = PasswordResetArticle.install!
puts "#{article.status} · #{Rails.application.routes.url_helpers.how_to_path(article)}"
