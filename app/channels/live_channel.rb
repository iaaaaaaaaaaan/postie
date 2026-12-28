# Refreshes an open page once a second at most, however much changes, and every 10 seconds for the times on it.
#
# A page has the signed name of its project, or of its event, or of the person who waits there to be added to a project.
# Whoever read it once keeps that name, so the signals go by another one, which no page has. They come only through
# here, where somebody has to be in the project.
class LiveChannel < ActionCable::Channel::Base
  extend Turbo::Streams::StreamName
  include Turbo::Streams::StreamName::ClassMethods

  periodically :refresh_if_changed, every: 1.second
  periodically :refresh, every: 10.seconds

  def subscribed
    # What changed before this page listened, at first or after a sleep, reached nobody.
    @changed = true
    @thing = GlobalID.parse(verified_stream_name_from_params)

    if may_listen?
      stream_for(@thing) { @changed = true }
    else
      reject
    end
  end

  private
    def refresh_if_changed
      refresh if @changed
    end

    def refresh
      @changed = false
      transmit ApplicationController.helpers.turbo_stream_refresh_tag(method: :morph, scroll: :preserve)
      lead_away unless may_listen?
    end

    # A page can miss a signal while it is busy, so somebody who is not in the project any more gets one each second, until
    # their page has left.
    def lead_away
      stop_all_streams
      @changed = true
    end

    def may_listen?
      if @thing.nil?
        false
      elsif @thing.model_class == User
        @thing == current_user.to_gid
      else
        in_project?
      end
    end

    def in_project?
      User.active.joins(:projects).exists?(id: current_user.id, projects: { id: project_id })
    end

    def project_id
      if @thing.model_class == Event
        Source.where(id: Event.where(id: @thing.model_id).select(:source_id)).pick(:project_id)
      else
        @thing.model_id
      end
    end
end
