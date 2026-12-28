class UnknownAddressesController < ApplicationController
  def show
    raise ActionController::RoutingError, "No route matches [GET] #{request.path.inspect}"
  end

  private
    # A program with a wrong address has to hear that it is wrong, and not get the page for a sign-in.
    def request_authentication
      show
    end
end
