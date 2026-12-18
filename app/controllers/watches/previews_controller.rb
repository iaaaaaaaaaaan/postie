# What postie finds at a URL with what a person filled in so far. Nothing of it is saved.
class Watches::PreviewsController < ApplicationController
  include WatchParams

  def create
    show Watch.for_new_source(watch_params)
  end

  def update
    show Watch.find(params[:watch_id]).tap { it.assign_attributes(watch_params) }
  end

  private
    def show(watch)
      @preview = Watch::Preview.new(watch)

      render :show, status: @preview.possible? ? :ok : :unprocessable_content
    end
end
