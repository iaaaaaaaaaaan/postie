class Connections::Drafts::RulesController < ApplicationController
  include DraftScoped

  before_action :take_over_page

  # About a field, with the value that it has in the event. A second value joins the rule that there is.
  def create
    draft.change_flow { |flow| add_rule(flow.find(params[:owner])["rules"]) }
    keep_and_draw
  end

  # With one more value.
  def update
    draft.change_flow { |flow| Flow::Rule.new(rules_of(flow)[index]).add(params[:value]) }
    keep_and_draw
  end

  def destroy
    draft.change_flow { |flow| rules_of(flow).delete_at(index) }
    keep_and_draw focus: "add-rule-#{owner_id}"
  end

  private
    def add_rule(rules)
      rule = Flow::Rule.about(params[:path], (Event::Fields.new(event).at(params[:path]) if event))
      same = rules.map { |hash| Flow::Rule.new(hash) }.find { |other| other.path == rule.path && other.takes_values? }
      if same && rule.takes_values?
        same.add rule.hash["right"]
      else
        rules << rule.hash
      end
    end

    def rules_of(flow)
      flow.find(owner_id)["rules"]
    end

    # As in "s1-0", the first rule of the step s1.
    def owner_id
      params[:id].split("-").first
    end

    def index
      params[:id].split("-").last.to_i
    end
end
