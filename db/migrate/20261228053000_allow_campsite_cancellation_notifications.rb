class AllowCampsiteCancellationNotifications < ActiveRecord::Migration[8.1]
  def up
    replace_inboxes "inbox IN ('campsite_review', 'finance', 'campsite_cancellation')"
  end

  def down
    execute "DELETE FROM reimbursement_subscriptions WHERE inbox = 'campsite_cancellation'"
    replace_inboxes "inbox IN ('campsite_review', 'finance')"
  end

  private

  def replace_inboxes(expression)
    constraint = connection.check_constraints(:reimbursement_subscriptions).find { |check| check.expression.match?(/\binbox\b/) }
    remove_check_constraint :reimbursement_subscriptions, name: constraint.name
    add_check_constraint :reimbursement_subscriptions, expression, name: "reimbursement_subscriptions_inbox"
  end
end
