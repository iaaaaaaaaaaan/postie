class ResendsController < ApplicationController
  def new
    @choice = Event::Choice.new(chosen_events, picked: params[:delivery_id].presence&.to_i)

    redirect_to wire_path(choose: 1), alert: "Choose at least one event." if @choice.events.empty?
  end

  # Each field has the deliveries of one connection, as the person saw them.
  def create
    again, second = ids_in(:again), ids_in(:second)
    deliveries = Current.project.deliveries
    sent = deliveries.where(id: again).send_again(by: Current.user) +
      deliveries.where(id: second).send_second_time(by: Current.user)

    # A second message gets a row of its own, and several are not in one place. Only one that goes again starts where it was.
    one = deliveries.find_by(id: again) if again.one? && second.none?

    redirect_to after_sending, status: :see_other, **helpers.sent_in_words(sent, again.size + second.size, about: (helpers.dom_id(one) if one))
  end

  private
    def chosen_events
      project = Current.project
      return project.events.where(id: params[:event_id] || params[:event_ids]) unless params[:all]

      source = project.sources.staying.find(params[:source_id]) if params[:source_id].present?
      cause = project.causes.find(params[:cause_id]) if params[:cause_id].present?
      filters = params.permit(:find, :range, :attention, :before, :newest).to_h.symbolize_keys
      Wire.new(project, source:, cause:, **filters).events
    end

    def ids_in(field)
      Array(params[field]).flat_map { it.to_s.split }.map(&:to_i).uniq
    end

    def after_sending
      params[:event_id].present? ? event_path(params[:event_id]) : wire_path
    end
end
