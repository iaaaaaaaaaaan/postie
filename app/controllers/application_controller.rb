class ApplicationController < ActionController::Base
  include Authentication
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  default_form_builder UiFormBuilder

  private
    # The wire, where a message can show whether a change of this destination or connection was a repair. Or nil.
    def after_repair(place)
      root_path if place.causes.unsettled.any?
    end
end
