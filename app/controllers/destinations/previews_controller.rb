# What a transform, saved or not, makes of events, and the request that postie would send for one of them.
# The page runs a flow of steps itself, but neither the JavaScript of a person nor the signing of a request.
class Destinations::PreviewsController < ApplicationController
  def create
    destination = Destination.find(params[:destination_id])
    subscription = Subscription.find(params[:subscription_id]) if params[:subscription_id]
    events = Event.where(id: params.expect(event_ids: []).first(Source::RECENT_EVENTS)).includes(:source).fitting(Source::RECENT_BYTES)
    outcomes = Transform.run_all(Transform.parse(params[:transform]), events.map(&:envelope), destination.kind)

    render json: { results: events.zip(outcomes).map { |event, outcome| result_of(destination, event, outcome, subscription) } }
  end

  private
    def result_of(destination, event, outcome, subscription)
      result = { id: event.id, logs: outcome.logs }

      case outcome
      in Transform::Sent(payload:, shown:, missing:, thread:)
        request = request_of(destination, event, payload, subscription) if event.id == params[:event_id].to_i
        result.merge(status: "send", payload:, shown:, missing:, thread:, request:)
      in Transform::Skipped
        result.merge(status: "skip")
      in Transform::Failed(message:)
        result.merge(status: "error", message:)
      end
    rescue Destination::Unsendable => error
      result.merge(status: "error", message: error.message)
    end

    # The request that would go out, or why a subscription keeps this event from its agent.
    def request_of(destination, event, payload, subscription)
      if (reason = subscription&.turns_away(event))
        { turned_away: reason }
      else
        destination.preview(Destination::Message.new(id: "postie-…", payload:, event:, subscription:))
      end
    end
end
