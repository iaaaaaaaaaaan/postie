require "test_helper"

class UiFormBuilderTest < ActionView::TestCase
  class Source
    include ActiveModel::Model

    attr_accessor :name, :team, :team_id

    validates :name, presence: true

    def self.model_name = ActiveModel::Name.new(self, nil, "Source")
  end

  CONTROLS = {
    text: ->(form, **options) { form.text_field :name, options },
    email: ->(form, **options) { form.email_field :name, options },
    url: ->(form, **options) { form.url_field :name, options },
    number: ->(form, **options) { form.number_field :name, options },
    password: ->(form, **options) { form.password_field :name, options },
    search: ->(form, **options) { form.search_field :name, options },
    textarea: ->(form, **options) { form.textarea :name, options },
    select: ->(form, **options) { form.select :name, %w[ github sentry ], options },
    checkbox: ->(form, **options) { form.checkbox :name, options },
    switch: ->(form, **options) { form.switch :name, options }
  }

  CONTROLS.each do |kind, control|
    test "a #{kind} control has its label and its hint" do
      form = render_form(Source.new) { |builder| control.call(builder, label: "Source", hint: "Shown in the list.") }
      field = form.at_css("#source_name")

      assert_select form, "label[for=source_name]", text: "Source"
      assert_equal "Shown in the list.", description_of(field, form)
      assert_nil field["aria-invalid"]
    end

    test "an invalid #{kind} control has its error, then its hint" do
      form = render_form(Source.new.tap(&:validate)) { |builder| control.call(builder, hint: "Shown in the list.") }
      field = form.at_css("#source_name")

      assert_equal "true", field["aria-invalid"]
      assert_equal "Name can't be blank Shown in the list.", description_of(field, form)
    end
  end

  test "a control for a foreign key has the error of its association" do
    source = Source.new.tap { |invalid| invalid.errors.add(:team, "must exist") }
    form = render_form(source) { |builder| builder.select :team_id, [ "Web" ] }
    field = form.at_css("#source_team_id")

    assert_equal "true", field["aria-invalid"]
    assert_equal "Team must exist", description_of(field, form)
  end

  test "what a hint has no room for opens below it, and is no part of the description" do
    [ :text_field, :select ].each do |control|
      form = render_form(Source.new) { |builder| builder.public_send(control, :name, *([ [] ] if control == :select), hint: "Shown in the list.", more: [ "When it changes", "Every list has the new one." ]) }

      assert_equal "Shown in the list.", description_of(form.at_css("#source_name"), form)
      assert_equal "When it changes Every list has the new one.", form.at_css(".field > details").text.squish
      assert_nil form.at_css("#source_name")["more"]
    end
  end

  test "a control without a hint or an error has no description" do
    form = render_form(Source.new) { |builder| builder.text_field :name }

    assert_nil form.at_css("#source_name")["aria-describedby"]
  end

  test "a field without a label is its control alone, so a row of filters can place it" do
    form = render_form(Source.new) { |builder| builder.select(:team, [ "Web" ], { label: false }, aria: { label: "Team" }) }

    assert_select form, "form > .select > select[aria-label=Team]"
    assert_select form, "label", false
  end

  test "a field has one of two sizes" do
    sizes = render_form(Source.new) { |builder| builder.text_field(:name, size: :sm) + builder.select(:team, [ "Web" ], { size: :sm }) + builder.text_field(:team_id) }

    assert_select sizes, ".input-sm", 2
    assert_select sizes, ".input[size]", false
    assert_raises(KeyError) { render_form(Source.new) { |builder| builder.text_field(:name, size: :missing) } }
  end

  test "a form without a model has no errors" do
    form = fragment(view.form_with(url: "/", scope: :source, builder: UiFormBuilder) { |builder| builder.text_field :name })

    assert_nil form.at_css("#source_name")["aria-invalid"]
  end

  test "a switch is a checkbox with the switch role" do
    form = render_form(Source.new) { |builder| builder.switch :name }

    assert_select form, "input[type=checkbox][role=switch]"
  end

  test "submit looks like a button and names its action" do
    form = render_form(Source.new) { |builder| builder.submit }

    assert_select form, "button.button[type=submit]", text: "Create Source"
  end

  private
    def render_form(source, &block)
      fragment(view.form_with(model: source, url: "/", builder: UiFormBuilder, &block))
    end

    def fragment(html)
      Nokogiri::HTML5.fragment(html)
    end

    def description_of(field, form)
      field["aria-describedby"].split.map { |id| form.at_css("##{id}").text }.join(" ")
    end
end
