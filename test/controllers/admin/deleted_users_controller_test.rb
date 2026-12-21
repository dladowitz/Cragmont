require "test_helper"

class Admin::DeletedUsersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:alex)
    @user = User.create!(first_name: "Former", last_name: "Climber", email: "former@example.com", password: "password")
    @user.roles << roles(:finance_admin)
    @signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: @user)
    @user.soft_delete!
    log_in_as @admin
  end

  test "site admins cannot see, restore or permanently delete accounts" do
    get admin_users_path
    assert_select "a[href=?]", admin_deleted_users_path, count: 0
    assert_select "a[href=?]", admin_user_path(@user), count: 0
    get admin_deleted_users_path, as: :json
    assert_response :forbidden
    patch restore_admin_deleted_user_path(@user), as: :json
    assert_response :forbidden
    delete admin_deleted_user_path(@user), as: :json
    assert_response :forbidden
    assert User.deleted.exists?(@user.id)
  end

  test "Super Admins can restore without granting former roles" do
    @admin.roles << roles(:platform_admin)
    get admin_deleted_users_path
    assert_response :success
    assert_select "a[href=?]", admin_deleted_users_path
    assert_select "td", text: @user.email
    assert_select "dialog", text: /cannot be undone/
    patch restore_admin_deleted_user_path(@user)
    assert_redirected_to admin_deleted_users_path
    assert_empty User.find(@user.id).roles
    assert_equal @user, @signup.reload.user
    delete admin_deleted_user_path(@user)
    assert_response :not_found
    assert User.exists?(@user.id)
  end

  test "retained signups do not put deleted users on trip email lists" do
    trip = @signup.trip
    assert_not_includes TripParticipantEmailList.new(trip).confirmed_email_addresses, @user.email
    assert_not_includes TripDetailsEmailRecipientList.call(trip).map(&:email), @user.email
    assert_equal @user, trip.campsite_signups.includes(:user).find(@signup.id).user
  end

  test "permanent deletion keeps another participant's registration and payment" do
    @admin.roles << roles(:platform_admin)
    guest = create_campsite_signup!(campsite: @signup.campsite, user: users(:sam), guest_of_signup: @signup, guest_position: 1)
    payment = guest.payments.create!(source: "stripe", status: "paid", amount_cents: 5500, created_by: @user)
    delete admin_deleted_user_path(@user)
    assert_not User.with_deleted.exists?(@user.id)
    assert_nil guest.reload.guest_of_signup_id
    assert_nil payment.reload.created_by_id
    assert_equal 5500, payment.amount_cents
  end

  test "permanent deletion removes the account and its signup" do
    @admin.roles << roles(:platform_admin)
    delete admin_deleted_user_path(@user)
    assert_redirected_to admin_deleted_users_path
    assert_not User.with_deleted.exists?(@user.id)
    assert_not CampsiteSignup.exists?(@signup.id)
  end

  test "Super Admins cannot remove themselves through profile deletion" do
    @admin.roles << roles(:platform_admin)
    delete profile_path, params: { confirmation_text: "Delete Me" }
    assert_redirected_to profile_path
    assert User.find(@admin.id).platform_admin?
  end
end
