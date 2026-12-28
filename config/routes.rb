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
  resources :projects, except: :show
  resources :memberships, only: %i[ create destroy ]
  scope module: :owner, as: :owner do
    resources :changes, only: :index do
      resource :undo, only: :create, module: :changes
    end
    resources :users, only: :index do
      scope module: :users do
        resource :deactivation, only: %i[ create destroy ]
        resource :ownership, only: :create
        resources :memberships, only: :create
      end
    end
  end

  scope "projects/:project_id" do
    get "/", to: "wire#show", as: :wire
    resources :events, only: :show do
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
        resource :pause, only: %i[ create destroy ]
        resource :draft, only: %i[ update destroy ] do
          scope module: :drafts do
            resources :steps, only: %i[ create destroy ]
            resources :cases, only: %i[ new create destroy ]
            resources :rules, only: %i[ create update destroy ]
            resources :fields, only: :index
            resources :versions, only: :update
            resource :branch, :pill, :mention, only: :show
            resource :test, :return, only: :create
          end
        end
      end
    end
    resource :lost_fields, only: :destroy
    resource :alert_channel, only: :update
    resources :destinations, except: :show do
      scope module: :destinations do
        resource :signing_secret, only: :update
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
        resources :refused_requests, only: %i[ index show ] do
          resource :body, only: :show, module: :refused_requests
        end
        resource :admission, only: :create
      end
    end

    resources :changes, only: :index do
      resource :undo, only: :create, module: :changes
    end

    resources :users, only: %i[ index new create destroy ] do
      scope module: :users do
        resource :admin, only: %i[ create destroy ]
      end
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

  # Whether postie stores webhooks and sends messages, for a monitor outside.
  get "ready" => "readiness#show"

  mount LetterOpenerWeb::Engine, at: "/letter_opener" if Rails.env.development?

  # Defines the root path route ("/")
  root "home#show"

  get "*path", to: "unknown_addresses#show", format: false
end
