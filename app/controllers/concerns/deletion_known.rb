# The page of something that is deleted leads to the change log, which says who deleted it, and when. So does a press on
# a page from before. Whatever else is not there has one page, which does not say whether it is there for somebody else.
module DeletionKnown
  extend ActiveSupport::Concern

  DELETABLE = %w[ Source Destination Connection ]

  included do
    rescue_from ActiveRecord::RecordNotFound, with: :show_deletion
    rescue_from ActionController::RoutingError, with: :show_nothing
  end

  private
    def show_deletion(missing)
      kind = missing.model.to_s.underscore
      place = "#{kind}:#{missing.id}"

      if missing.model.in?(DELETABLE) && Current.project&.change_log&.at(place)&.exists?
        flash.keep
        flash[:info] ||= "This #{kind} is deleted." unless flash[:alert]
        redirect_to changes_path(at: place), status: :see_other
      else
        show_nothing missing
      end
    end

    def show_nothing(missing)
      raise missing unless Current.user

      render "application/nothing", formats: :html, layout: "application", status: :not_found
    end
end
