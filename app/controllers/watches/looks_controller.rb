class Watches::LooksController < ApplicationController
  def create
    watch = Watch.find(params[:watch_id])
    look = Watch.look_at(watch.id)

    if look.nil?
      redirect_to watch.source, status: :see_other, alert: "postie checks this URL at this moment. Reload the page to see what it finds."
    else
      redirect_to watch.source, status: :see_other, (look.passed? ? :notice : :alert) => look.note
    end
  end
end
