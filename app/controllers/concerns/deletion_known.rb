# The page of something that is deleted leads to the change log, which says who deleted it, and when. So does a press on
# a page from before.
module DeletionKnown
  extend ActiveSupport::Concern

  included do
    rescue_from ActiveRecord::RecordNotFound, with: :show_deletion
  end

  private
    def show_deletion(missing)
      kind = missing.model.to_s.underscore
      place = "#{kind}:#{missing.id}"
      raise missing unless Current.project.change_log.at(place).exists?

      flash.keep
      flash[:info] ||= "This #{kind} is deleted." unless flash[:alert]
      redirect_to changes_path(at: place), status: :see_other
    end
end
