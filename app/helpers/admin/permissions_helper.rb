module Admin::PermissionsHelper
  ROLE_LABELS = Role::NAMES.values_at("platform_admin", "super_admin", "technical_admin", "finance_admin", "trip_admin").freeze

  # Documentation only. Controllers and policies enforce access.
  TASKS = {
    "Backend" => [
      [ "Permissions", "View", "View", "View", nil, nil ],
      [ "Sensitive Admins · Super Admins", "Add and remove", "View and add first", "View", nil, nil ],
      [ "Sensitive Admins · Technical Admins", "Add and remove", "View and add first", "Add and remove", nil, nil ],
      [ "Sensitive Admins · Financial Admins", "Add and remove", "View", "View", nil, nil ],
      [ "Deleted Users", "View, restore and permanently delete", nil, nil, nil, nil ],
      [ "Jobs", "Schedule and run", "View", "Schedule and run", nil, nil ],
      [ "PayPal switch values in Jobs", "View", "View", nil, nil, nil ],
      [ "Memory, recordings and storage limit", "Manage", "View", "Manage", nil, nil ],
      [ "Storage alerts", nil, "Receive", nil, nil, nil ],
      [ "Analytics", "View", "View", nil, nil, "View" ]
    ],
    "Finances" => [
      [ "Club payment provider", "Edit", nil, "View", "View", nil ],
      [ "Individual payment providers", "Edit", nil, nil, "View", nil ],
      [ "Campsite processing fees", "Edit", nil, nil, nil, nil ],
      [ "Reimbursement accounts", "Manage", nil, nil, "Manage", nil ],
      [ "Reimbursement requests", "View, deny and pay", nil, nil, "View, deny and pay", nil ],
      [ "Campsite reimbursements", "View and pay", nil, nil, "View and pay", nil ]
    ],
    "Trips" => [
      [ "Campsite cancellations", "Request and review", "Request", nil, "Request and review", nil ],
      [ "Campsite Review", "Confirm and assign", "Confirm and assign", nil, nil, "Confirm and assign" ],
      [ "Trips and trip details emails", "Manage", "Manage", nil, "View", "Manage" ],
      [ "Create, delete or restore trips", "Manage", "Manage", nil, nil, "Manage" ],
      [ "Assign campsite coordinators", "Assign", "Assign", nil, nil, "Assign" ],
      [ "Campsites and participants", "Manage", "Manage", nil, "View", "Manage" ],
      [ "Camping payments and refunds", "Manage", "Manage", nil, "Manage", "Manage" ],
      [ "Trip reports", "Manage", "Manage", nil, nil, "Manage" ]
    ],
    "Club and support" => [
      [ "Signed waivers", "View", "View", "View", "View", "View" ],
      [ "Waiver history, legal costs and ZIP backup", "View and download", "View and download", nil, nil, nil ],
      [ "Draft, publish and reset waivers", "Manage", nil, nil, nil, nil ],
      [ "User directory and profiles", "Manage", "Manage", nil, "View", "Profiles only" ],
      [ "Assign Site and Trip Admin roles", "Assign", "Assign", nil, nil, nil ],
      [ "Partners and campgrounds", "Manage", "Manage", nil, nil, "Manage" ],
      [ "Page Copy", "Edit", "Edit", nil, nil, "Edit class reminder" ],
      [ "Trip details email templates", "Edit", "Edit", nil, nil, nil ],
      [ "Publish club resources", "Publish", "Publish", nil, nil, "Publish" ],
      [ "Help requests", "Reply and resolve", "Reply and resolve", nil, "Reply and resolve", "Reply and resolve" ],
      [ "Help notification subscribers", "Manage", "Manage", nil, nil, nil ],
      [ "Admin and public How-To articles", "Edit and publish", "Edit and publish", nil, "Edit and publish", "Edit and publish" ]
    ]
  }.freeze
end
