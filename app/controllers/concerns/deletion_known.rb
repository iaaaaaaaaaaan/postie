# The page of something that is gone leads to the change log, which says who deleted it, and when.
module DeletionKnown
  extend ActiveSupport::Concern

  included do
    rescue_from ActiveRecord::RecordNotFound, with: :show_deletion
  end

  private
    def show_deletion(missing)
      place = place_in_log
      raise missing unless Change.at(place).exists?

      flash.keep
      flash[:info] = "This #{place[/\w+/]} is deleted." unless flash[:alert]
      redirect_to changes_path(at: place), status: :see_other
    end

    def place_in_log = "#{controller_name.singularize}:#{params[:id]}"
end
