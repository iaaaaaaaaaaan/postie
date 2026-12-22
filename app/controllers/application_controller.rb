class ApplicationController < ActionController::Base
  include Authentication
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  default_form_builder UiFormBuilder

  private
    # A change of a destination or connection that has something to repair leads to the wire, where its card shows whether it worked.
    def repairing?(place)
      place.causes.unsettled.any?
    end
end
