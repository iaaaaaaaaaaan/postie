class Connections::Drafts::TestsController < ApplicationController
  include DraftScoped

  before_action :take_over_page

  # Sends the event for real, through the draft as it is on the page.
  def create
    draft.keep
    @test = send_test if event && draft.destination
    draw
  end

  private
    def send_test
      TestDelivery.new(destination: draft.destination, event:, transform: draft.flow.to_transform).deliver do
        let_other_requests_run unless event.large?
      end
    end
end
