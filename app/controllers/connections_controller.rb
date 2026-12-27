class ConnectionsController < ApplicationController
  include DraftScoped, DeletionKnown

  def index
    @connections = Connection.by_name
    @deletions = Change.deletions_of(@connections)
    @backlogs = Delivery.pending.group(:connection_id).count
  end

  def new
    flash.now[:alert] = going_words if going_words
  end

  def create
    take_over_page
    @connection = draft.result

    if made = @connection.save_once
      draft.destroy if draft.persisted?
      redirect_to (first_run? ? root_path : connections_path), notice: "Created #{made.name}.", about: helpers.dom_id(made)
    else
      keep_and_draw status: :unprocessable_content
    end
  end

  def edit
    draft
  end

  # A question comes first where a save would do more than its person can know.
  def update
    take_over_page
    @connection = draft.result

    if @connection.invalid?
      keep_and_draw status: :unprocessable_content
    elsif @question = question_before_save
      keep_and_draw
    else
      @connection.save!
      draft.destroy if draft.persisted?
      redirect_to (first_run? || repairing?(@connection) ? root_path : connections_path), status: :see_other, notice: "Updated #{@connection.name}.", about: helpers.dom_id(@connection, :change)
    end
  end

  def destroy
    connection = Connection.working.find(params[:id])
    deletion = connection.delete_later
    redirect_to connections_path, status: :see_other, notice: "Deleting #{connection.name}.", about: nil, undo: deletion.id
  end

  private
    # Only the page on which a person works has a place for words about that.
    def tell_deletion(missing)
      action_name == "update" && request.format.turbo_stream? ? super : show_deletion(missing)
    end

    # As in connections/new.
    def connection_id
      params[:id] || NEW
    end

    def question_before_save
      if draft.outdated?
        :outdated
      elsif params[:stop].blank? && stops_everything?
        :stops_everything
      end
    end

    # Whether some of the recent events go out now, and none would after a save.
    def stops_everything?
      return false if preview.sends_any?

      @going = Flow::Preview.new(Flow.new(draft.connection.transform, draft.connection.destination.kind), examples.events)
      @going.sends_any?
    end

    # The wire goes on with a first run once there is a connection.
    def first_run? = FirstRun.new.step.in?(%i[ event message ])

    # An old link can name an end that is about to go, and the form has the others only.
    def going_words
      @going_words ||= [ Source.find_by(id: params[:source_id]), Destination.find_by(id: params[:destination_id]) ].compact.select(&:going?).map(&:name).presence&.then do |names|
        "#{names.to_sentence} #{names.many? ? "are" : "is"} about to be deleted, so nothing new connects to #{names.many? ? "them" : "it"}."
      end
    end
end
