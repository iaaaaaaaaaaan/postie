# What a transform, saved or not, makes of events, and the request that postie would send for one of them.
# The page runs a flow of steps itself, but neither the JavaScript of a person nor the signing of a request.
class Destinations::PreviewsController < ApplicationController
  def create
    destination = Destination.find(params[:destination_id])
    events = Event.where(id: params.expect(event_ids: []).first(Source::RECENT_EVENTS)).includes(:source).fitting(Source::RECENT_BYTES)
    outcomes = Transform.run_all(Transform.parse(params[:transform]), events.map(&:envelope), destination.kind, large: events.any? { Transform.large?(it.body.bytesize) })

    render json: { results: events.zip(outcomes).map { |event, outcome| result_of(destination, event, outcome) } }
  end

  private
    def result_of(destination, event, outcome)
      result = { id: event.id, logs: outcome.logs }

      case outcome
      in Transform::Sent(payload:, shown:, missing:, thread:)
        request = destination.preview(message_of(destination, event, payload, thread)) if event.id == params[:event_id].to_i
        result.merge(status: "send", payload:, shown:, missing:, thread:, request:)
      in Transform::Skipped
        result.merge(status: "skip")
      in Transform::Failed(message:)
        result.merge(status: "error", message:)
      end
    rescue Destination::Unsendable => error
      result.merge(status: "error", message: error.message)
    end

    # As a delivery would send it, with the issue that a tracker has for it.
    def message_of(destination, event, payload, value)
      connection = Connection.new(source: event.source, destination:, transform: Transform.parse(params[:transform]))
      conversation = Conversation.peek(connection, value) if destination.class.tracker?

      Destination::Message.new(id: "postie-…", payload:, event:, conversation:)
    end
end
