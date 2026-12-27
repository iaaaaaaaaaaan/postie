class Connections::Drafts::CasesController < ApplicationController
  include DraftScoped

  before_action :take_over_page, except: :new

  # The values that a field has in the recent events, each for a case.
  def new
    @case_fields = Flow::CaseFields.new(draft.sender, examples.events)
    @path = params[:path] || @case_fields.suggested.first
    @values = @case_fields.values_at(@path)
    @taken = draft.flow.values_with_a_case(params[:route], @path)
  end

  def create
    draft.change_flow { |flow| @added = flow.add_case(params[:route], **new_case) }
    keep_and_draw
  end

  def destroy
    draft.change_flow { |flow| flow.remove_case(params[:id]) }
    keep_and_draw focus: params[:focus]
  end

  private
    # For a value that a person picked, for a field that they dropped, or without rules for one who writes them.
    def new_case
      return {} unless params[:path]

      value = params.fetch(:value) { Event::Fields.new(event).at(params[:path]) if event }
      rule = Flow::Rule.about(params[:path], value)
      { rules: [ rule.hash ], label: rule.hash["right"] || Event::Fields.short(params[:path]) }
    end
end
