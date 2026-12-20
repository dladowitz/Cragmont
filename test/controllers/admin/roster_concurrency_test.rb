require "test_helper"

class Admin::RosterConcurrencyTest < ActionDispatch::IntegrationTest
  # Separate connections must see commits to exercise the PostgreSQL row locks.
  self.use_transactional_tests = false

  test "two simultaneous Site Admin requests can fill each first slot only once" do
    actor = users(:alex)
    second = User.create!(first_name: "Second", last_name: "Candidate", email: "second-candidate@example.test", password: "password")
    candidates = [ users(:sam).id, second.id ]
    sessions = candidates.map do
      open_session do |browser|
        browser.post session_path, params: { email: actor.email, password: "password" }
      end
    end
    { technical_admin: admin_technical_admins_path, platform_admin: admin_super_admins_path }.each do |slug, path|
      assert_empty roles(slug).users
      ready = Queue.new
      start = Queue.new
      requests = sessions.each_with_index.map do |browser, index|
        Thread.new do
          ready << true
          start.pop
          browser.post path, params: { user_id: candidates[index] }, as: :json
          browser.response.status
        end
      end
      requests.size.times { ready.pop }
      requests.size.times { start << true }
      assert_equal [ 303, 403 ], requests.map(&:value).sort
      assert_includes candidates, roles(slug).users.reload.sole.id
    end
  ensure
    if candidates
      UserRole.where(user_id: candidates, role_id: [ roles(:technical_admin).id, roles(:platform_admin).id ]).delete_all
      second.destroy!
    end
  end
end
