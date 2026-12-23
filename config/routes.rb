Rails.application.routes.draw do
  resource :session, only: %i[ new create destroy ]

  if Rails.configuration.x.oidc.issuer
    get "auth/oidc/callback", to: "sessions/oidc#create"
    get "auth/oidc/initiate", to: "sessions/oidc#initiate"
    get "auth/failure", to: "sessions/oidc#failure"
  end

  resources :passwords, param: :token, only: %i[ new create edit update ]

  # Every verb has a route, because Rails logs the path of a request without one.
  match "passwords/*token", to: "passwords#edit", via: :all, format: false
  match "hooks/*token", to: "hooks#create", via: :all, format: false, as: :hook

  resource :account, only: :show
  resources :events, only: %i[ index show ] do
    scope module: :events do
      resource :body, only: :show
      resource :release, only: :create
    end
  end
  resources :resends, only: %i[ new create ]
  resources :deliveries, only: [] do
    scope module: :deliveries do
      resource :dismissal, only: :create
    end
  end
  resources :causes, only: [] do
    scope module: :causes do
      resource :check, :dismissal, only: :create
    end
  end
  resources :connections, except: :show do
    scope module: :connections do
      resources :versions, only: :show
      resource :pause, only: %i[ create destroy ]
    end
  end
  resource :lost_fields, only: :destroy
  resources :destinations, except: :show do
    scope module: :destinations do
      resource :signing_secret, only: :update
      resource :preview, :test, only: :create
    end
  end
  # What postie looks at itself, for a source that gets no webhooks.
  resources :watches, path: "sources/watches", only: %i[ new create edit update ] do
    collection { resource :preview, only: :create, module: :watches, as: :watches_preview }
    scope module: :watches do
      resource :preview, only: :update
      resource :look, only: :create
      resource :newest_item, only: :create
    end
  end
  resources :sources do
    scope module: :sources do
      resource :kind, :token, only: :update
      resource :signature_check, only: :update
      resource :signing_secret, only: %i[ create update ]
      resources :retired_credentials, only: :destroy
      resources :samples, only: :create
      resources :pastes, only: :create
      resources :url_checks, only: :create
      resources :refused_requests, only: %i[ index show ]
      resource :admission, only: :create
      resources :events, only: :index
    end
  end

  resources :changes, only: :index do
    resource :undo, only: :create, module: :changes
    resource :deletion, only: :show, module: :changes
  end

  resources :users, only: %i[ index new create ] do
    scope module: :users do
      resource :deactivation, only: %i[ create destroy ]
      resource :handles, only: %i[ edit update ]
    end
  end

  namespace :scim, path: "scim/v2", format: false do
    constraints id: /[1-9][0-9]*/ do
      resources :users, path: "Users", only: %i[ index show create update destroy ]
      match "Users(/:id)", to: "users#method_not_allowed", via: :all, as: nil
    end
    resource :service_provider_config, path: "ServiceProviderConfig", only: :show
    resources :groups, path: "Groups", only: :index
    match "(*path)", to: "base#not_found", via: :all, as: nil
  end

  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  if Rails.env.local?
    get "components", to: "components#index"
    get "components/explorer", to: "components#explorer"
    match "components", to: redirect("/components", status: 303), via: %i[ post delete ]
  end

  mount LetterOpenerWeb::Engine, at: "/letter_opener" if Rails.env.development?

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Defines the root path route ("/")
  root "wire#show"
end
