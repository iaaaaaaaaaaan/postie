class Watches::NewestItemsController < ApplicationController
  def create
    watch = Watch.find(params[:watch_id])

    if event = watch.send_newest
      redirect_back_or_to watch.source, status: :see_other, notice: "Made an event of the newest item. It is event #{event.id}.", about: helpers.dom_id(event)
    else
      redirect_back_or_to watch.source, status: :see_other, alert: "The URL lists no item yet."
    end
  rescue Watch::Unreadable => problem
    redirect_back_or_to watch.source, status: :see_other, alert: problem.message
  end
end
