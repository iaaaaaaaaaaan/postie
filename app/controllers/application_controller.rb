class ApplicationController < ActionController::Base
  include Authentication
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  default_form_builder UiFormBuilder

  # The dom_id of what a notice is about, for a page that says that itself, as each scene of a first run does. With the ID of a
  # deletion that was just announced, the notice has the button that takes it back.
  add_flash_types :about, :undo

  private
    # A change of a destination or connection that has something to repair leads to the wire, where its row shows whether it worked.
    def repairing?(place)
      place.causes.unsettled.any?
    end
end
