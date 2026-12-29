module Admin::UsersHelper
  GROUP_RESULTS = {
    "added" => [ "Added", :success ],
    "removed" => [ "Removed", :success ],
    "already_present" => [ "Already a member", :success ],
    "already_absent" => [ "Already absent", :success ],
    "protected" => [ "Protected or mismatched entry", :danger ],
    "review" => [ "Review Google response", :danger ],
    "invalid_address" => [ "Missing or invalid email", :danger ],
    "disabled" => [ "Group sync disabled", :danger ],
    "failed" => [ "Sync failed", :danger ],
    "queue_failed" => [ "Could not queue", :danger ],
    "superseded" => [ "Canceled or expired", :warning ]
  }.freeze

  def group_change_badge(change)
    return GROUP_RESULTS.fetch(change.status) unless change.status == "pending"
    return [ "Expired", :danger ] if change.created_at <= 15.minutes.ago

    [ change.attempts.zero? ? "Pending" : "Retry pending", :warning ]
  end
end
