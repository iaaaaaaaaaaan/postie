# For anybody else, there is no such address.
module OwnerOnly
  extend ActiveSupport::Concern

  included do
    before_action :require_owner
  end

  private
    def require_owner
      raise ActionController::RoutingError, "Only the owner has this address." unless Current.user.owner?
    end
end
