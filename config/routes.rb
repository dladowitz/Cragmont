Rails.application.routes.draw do
  get "ui/components", to: "ui/components#index", as: :ui_components if Rails.env.development? || Rails.env.test?

  root "home#index"
  get "about", to: "club#about", as: :about
  get "membership", to: "club#membership", as: :membership
  get "history", to: "club#history", as: :history
  get "join-the-list", to: "club#join_the_list", as: :join_the_list
  get "join-whatsapp", to: "club#join_whatsapp", as: :join_whatsapp
  get "join-whatsapp/qr", to: "club#whatsapp_qr", as: :whatsapp_qr
  get "past-trips", to: "trips#public_past_trips", as: :past_trips
  get "trip-reports", to: "club#trip_reports", as: :trip_reports
  get "trip-reports/:id", to: "trip_reports#show", as: :trip_report
  get "trip-reports/:id/photos/:photo_id", to: "trip_reports#photo", as: :photo_trip_report
  get "trips/:trip_id/report", to: "trip_reports#show", as: :trip_trip_report
  resources :resources, only: %i[new create edit update destroy] do
    post :image, on: :collection
    post :preview, on: :collection
  end
  scope "resources/:category", constraints: { category: Regexp.union(Resource::CATEGORIES.keys) } do
    get "", to: "resources#index", as: :resource_category
    get ":id", to: "resources#show", as: :resource_article, constraints: { id: /\d+/ }
  end
  scope "/api/v1", module: "admin", as: "api_v1", defaults: { format: :json } do
    resources :trip_reports, only: %i[index show create update] do
      patch :publish, on: :member
      patch :hide, on: :member
      post :photos, on: :member
    end
  end
  get "/.well-known/openapi.json", to: redirect("/openapi.json")

  namespace :api, defaults: { format: :json } do
    namespace :v1 do
      resources :campgrounds, only: %i[index create]
      resources :trips, only: %i[index show create update] do
        resources :campsites, only: %i[index create update]
      end
    end
  end

  if Rails.env.development? || Rails.env.staging?
    letter_opener_access = lambda do |request|
      Rails.env.development? || User.find_by(id: request.session[:user_id])&.site_admin_access?
    end

    constraints letter_opener_access do
      mount LetterOpenerWeb::Engine, at: "/admin/letter_opener"
    end
  end

  resources :account_recoveries, only: %i[edit update], param: :token
  resource :registration, only: %i[new create]
  resource :session, only: %i[new create destroy]
  resources :how_tos, path: "how-to", only: %i[index show] do
    get :download, on: :member
    get "images/:image_id", action: :image, as: :image, on: :member
  end
  resources :password_resets, only: %i[new create edit update], param: :token
  get "waiver_requests/:token", to: "waiver_requests#new", as: :waiver_request
  post "waiver_requests/:token", to: "waiver_requests#create"
  resources :reimbursements, except: :destroy do
    get :requests, on: :collection
    patch :withdraw, on: :member
    get "receipts/:attachment_id", on: :member, action: :receipt, as: :receipt
  end
  resources :my_trips, path: "my-trips", only: :index do
    get :coordinated, on: :collection
  end
  resources :my_campsites, path: "my-finances/campsites", only: %i[index update] do
    patch :retract_report, on: :member
    resource :cancellation, only: %i[show update], controller: "campsite_cancellations"
  end
  resource :profile, only: %i[show edit update destroy] do
    resource :club_email_group, only: :show, controller: "profile_club_email_groups"
    resource :waiver, only: %i[new create], controller: "profile_waivers"
    resource :payout_destination, only: %i[edit update destroy], controller: "profile_payout_destinations"
  end
  get "help", to: "help_requests#new", as: :new_help_request
  post "help", to: "help_requests#create", as: :create_help_request
  resources :help_requests, only: %i[index show] do
    post :reply, on: :member
  end
  post "stripe/webhooks", to: "stripe_webhooks#create"
  post "paypal/webhooks", to: "paypal_webhooks#create"
  get "paypal/checkout/return", to: "paypal_checkouts#show", as: :paypal_checkout_return
  get "paypal/checkout/:token", to: "paypal_checkouts#choose", as: :paypal_checkout
  post "paypal/checkout/:token/capture", to: "paypal_checkouts#capture", as: :paypal_checkout_capture
  resource :campsite_cancellation, only: %i[show update]
  get "payment_requests/:token", to: "trip_payment_requests#show", as: :trip_payment_request

  resources :trips, only: %i[index show] do
    get "calendar", to: "trip_calendars#index", on: :collection, defaults: { format: :ics }
    get "calendar", to: "trip_calendars#show", on: :member, defaults: { format: :ics }
    get "past-trips", to: "trips#past_trips", as: :past_trips, on: :collection
    get "what-to-expect", on: :collection
    get "day-trip-what-to-expect", to: "trips#day_trip_what_to_expect", as: :day_trip_what_to_expect, on: :collection
    get "how-to-think-about-safety", to: "trips#safety", as: :safety, on: :collection
    get :waiver, on: :member
    resource :day_trip_signup, only: %i[create destroy]
    resource :class_signup, only: %i[create destroy]
    resource :climbing_partner_request, only: %i[create destroy]
    post "guest_waiver_emails/:id", to: "guest_waiver_emails#create", as: :guest_waiver_email
    resources :campsites, only: [] do
      resource :campsite_signup, only: %i[create destroy] do
        patch :guest_password
        patch :participant_password
      end
    end
  end

  namespace :admin do
    resources :waivers, only: %i[index show] do
      get :backup, on: :collection
    end
    resources :waiver_versions, only: %i[index show create edit update] do
      get :people, on: :collection
      post :preview, on: :collection
      post :publish, on: :member
      post :reset, on: :collection
      get :pdf, on: :member
      post :documents, on: :member
      get "documents/:document_id", on: :member, action: :document, as: :document
    end
    resources :how_tos, path: "how-to" do
      member do
        get :preview
        get :download
        post :publish
        post :duplicate
        post :move_to_draft
        post :archive
        post :restore
        get "images/:image_id", action: :image, as: :image
      end
    end
    resources :trip_reports, except: :destroy do
      patch :publish, on: :member
      patch :hide, on: :member
      post :photos, on: :member
      post :refresh_cover, on: :member
      get :preview, on: :member
      get "photos/:photo_id", action: :photo, on: :member, as: :photo
    end
    root to: "base#landing"
    resources :permissions, only: :index
    resources :sensitive_admins, only: :index
    get "technical_admins", to: "sensitive_admins#index", as: :technical_admins
    post "technical_admins", to: "sensitive_admins#add_technical"
    post "super_admins", to: "sensitive_admins#add_super", as: :super_admins
    post "financial_admins", to: "sensitive_admins#add_financial", as: :financial_admins
    delete "super_admins/:user_id", to: "sensitive_admins#remove_super", as: :super_admin
    delete "technical_admins/:user_id", to: "sensitive_admins#remove_technical", as: :technical_admin
    delete "financial_admins/:user_id", to: "sensitive_admins#remove_financial", as: :financial_admin
    get "finances/payment_settings/individual", to: "payment_providers#individual", as: :individual_payment_settings
    get "content", to: "content#index", as: :content
    get "finances/payment_settings", to: "finances#payment_settings", as: :payment_settings
    patch "finances/payment_provider", to: "payment_providers#update_default", as: :payment_provider
    patch "finances/processing_fees", to: "finances#update_processing_fees", as: :processing_fees
    resources :jobs, only: %i[index update] do
      post :run_now, on: :member
    end
    get "analytics", to: "analytics#index", as: :analytics
    get "memory", to: "memory#show", as: :memory
    resources :memory_recordings, path: "memory/recordings", only: %i[create show destroy]
    patch "memory/disable", to: "memory_recordings#disable", as: :disable_memory
    patch "memory/limit", to: "memory#update_limit", as: :memory_limit
    delete "memory/limit", to: "memory#clear_limit"
    get "memory/upload_storage", to: "memory#upload_storage", as: :memory_upload_storage, defaults: { format: :json }
    get "memory/sample", to: "memory#sample", as: :memory_sample, defaults: { format: :json }
    resource :campsite_cancellation_notifications, path: "finances/campsite_reimbursements/cancellations/notifications",
      controller: :reimbursement_notifications, only: %i[show update], defaults: { inbox: "campsite_cancellation" }
    resource :campsite_review_notifications, path: "campsite_reviews/notifications", controller: :reimbursement_notifications,
      only: %i[show update], defaults: { inbox: "campsite_review" }
    resource :finance_reimbursement_notifications, path: "finances/reimbursement_requests/notifications", controller: :reimbursement_notifications,
      only: %i[show update], defaults: { inbox: "finance" }
    resources :campsite_reviews, only: %i[index edit update] do
      patch :deny, on: :member
      get "receipts/:attachment_id", on: :member, action: :receipt, as: :receipt
    end
    scope "campsite_reviews/:reimbursement_request_id", as: :reimbursement_request do
      resource :campsite, only: %i[new create], controller: "reimbursement_request_campsites"
      resource :trip, only: %i[new create], controller: "trips"
    end
    resources :reimbursement_requests, path: "finances/reimbursement_requests", only: %i[index edit update] do
      member do
        patch :deny
        patch :record_manual_reimbursement
        get :venmo
        get :paypal_me
        get :review_payout
        post :send_payout
        get :payout_history
      end
      get "receipts/:attachment_id", on: :member, action: :receipt, as: :receipt
    end
    get "finances/campsite_reimbursements/:id/payment_link", to: "campsite_reimbursements#payment_link", as: :campsite_payment_link
    resources :campsite_cancellations, path: "finances/campsite_reimbursements/cancellations", only: %i[index create] do
      post :resend, on: :member
      patch :stop_reminders, on: :member
      patch :review, on: :member
    end
    get "finances/campsite_reimbursements", to: "campsite_reimbursements#index", as: :campsite_reimbursements
    resources :site_content, path: "content/settings", param: :key, only: %i[edit update]
    resources :content_pages, param: :slug, only: %i[edit update] do
      post :preview, on: :collection
    end
    resources :trip_details_email_templates, only: %i[index edit update] do
      post :preview, on: :collection
    end
    resources :help_requests, only: %i[index show] do
      post :reply, on: :member
      patch :resolve, on: :member
    end
    resources :help_notification_subscribers, only: %i[index create destroy]
    resources :deleted_users, only: %i[index destroy] do
      patch :restore, on: :member
    end
    resources :users do
      get :financial_activity, on: :member
      resource :email_groups, only: :show, controller: "user_email_groups"
      patch "payment_provider", to: "payment_providers#update_user", as: :payment_provider
      post :email_waiver_request, on: :member
      resource :payout_destination, only: %i[edit update destroy], controller: "user_payout_destinations"
    end
    resources :campgrounds
    resources :partner_companies
    resources :trips do
      patch :restore, on: :member
      get "readiness", to: "trip_readiness#show", as: :readiness, on: :member
      get "post_trip", to: "trip_post_trip#show", as: :post_trip, on: :member
      get "participant_emails", to: "trip_participant_emails#show", as: :participant_emails, on: :member
      patch "readiness/:task_key", to: "trip_readiness#update", as: :readiness_task, on: :member
      resource :trip_details_email, only: %i[show new create edit update], controller: "trip_details_emails" do
        post :markdown_preview
        get :preview
        patch :preview
        patch :reset_from_template
        post :deliver
      end
      resources :transactions, only: :index, controller: "trip_transactions" do
        post :refund, on: :member
      end
      resources :campsites, except: %i[index show] do
        patch :enable_direct_signups, on: :member
        patch :enable_waitlist_mode, on: :member
        patch :record_registration_reimbursement, on: :member
        get :review_registration_payout, on: :member
        post :send_registration_payout, on: :member
        post :cancel_registration_payout, on: :member
        get :registration_reimbursement_history, on: :member
      end
      resources :campsite_parking_spots, only: :update
      resources :campsite_signups, only: %i[create] do
        patch :make_waitlist_eligible, on: :member
        patch :revoke_waitlist_eligibility, on: :member
        patch :move_to_campsite, on: :member
        patch :move_to_waitlist, on: :member
        post :email_participant_link, on: :member
        delete :remove_from_campsite, on: :member
        delete :remove_from_waitlist, on: :member
      end
      resources :day_trip_signups, only: [] do
        patch :move_to_waitlist, on: :member
        patch :move_onto_trip, on: :member
        delete :remove, on: :member
      end
      resources :class_signups, only: [] do
        delete :remove, on: :member
      end
      resources :trip_payment_requests, only: %i[create] do
        post :email, on: :member
        patch :cancel, on: :member
      end
    end
  end
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check
  match "/404", to: "errors#not_found", via: :all

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Defines the root path route ("/")
  # root "posts#index"
end
