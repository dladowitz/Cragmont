class PasswordResetArticle
  TITLE = "Reset your password".freeze

  def self.install!
    HowTo.transaction do
      HowTo.connection.execute("LOCK TABLE how_tos IN SHARE ROW EXCLUSIVE MODE")
      HowTo.public_guides.find_by("content->>'title' = ?", TITLE) || create!
    end
  end

  def self.create!
    routes = Rails.application.routes.url_helpers
    screenshot = ->(name) { StringIO.new(Rails.root.join("db/data/password_reset/#{name}.png").binread) }
    steps = [
      { text: "Open [Log in](#{routes.new_session_path}) and choose **Forgot password?** You can leave both fields blank.", upload: screenshot.call("login") },
      { text: "Enter the **Email** address you use for Cragmont and select **Send reset link**. If Cragmont can’t find your account, check the spelling or try another address you may have used.", upload: screenshot.call("request") },
      { text: "Check your inbox for **Reset your Cragmont password** and follow the **Reset password** link. It expires in 48 hours. If you requested more than one link, use the newest email. If the link has expired, [request a new one](#{routes.new_password_reset_path})." },
      { text: "On **Choose a new password**, enter your new password in both **Password** and **Password confirmation**. Select **Reset password**.", upload: screenshot.call("reset") },
      { text: "Cragmont takes you back to **Log in**. Enter your email and new password, then select **Log in**." }
    ]
    article = HowTo.public_guides.new
    article.save_content!(title: TITLE, permissions: [ "Member", "Non-member" ], steps: steps, version: 0)
    article.publish!(version: article.lock_version)
    article
  end
  private_class_method :create!
end
