class UiFormBuilder < ActionView::Helpers::FormBuilder
  # A field is md. In the flow of the editor and in its menus it is sm, as a button there is.
  SIZES = { sm: "input input-sm", md: "input" }.freeze

  %i[ text_field email_field url_field number_field password_field search_field textarea ].each do |control|
    define_method(control) do |method, options = {}|
      field(method, options) { |attributes| super(method, attributes) }
    end
  end
  alias_method :text_area, :textarea

  def select(method, choices = nil, options = {}, html_options = {}, &block)
    field(method, { **html_options, **options.slice(:label, :hint, :more, :size) }) do |attributes|
      control = super(method, choices, options.except(:label, :hint, :more, :size), attributes, &block)
      @template.tag.div(@template.safe_join([ control, @template.ui_icon(:chevron_down) ]), class: "select")
    end
  end

  def checkbox(method, options = {}, checked_value = "1", unchecked_value = "0")
    control_class = options[:role] == "switch" ? "switch" : "checkbox"

    field(method, options, field_class: "field field-check", control_class:) do |attributes|
      super(method, attributes, checked_value, unchecked_value)
    end
  end
  alias_method :check_box, :checkbox

  def switch(method, options = {}, checked_value = "1", unchecked_value = "0")
    checkbox(method, { **options, role: "switch" }, checked_value, unchecked_value)
  end

  def submit(value = nil, options = {})
    value, options = nil, value if value.is_a?(Hash)

    @template.ui_button(value || submit_default_value, type: "submit", variant: :primary, **options)
  end

  private
    # What there is to know beyond the hint opens below it: the words to press, and what they open. An error can come in the
    # options, for a form without a model. A field in a row of filters has label: false, and its name
    # in aria-label.
    def field(method, options, field_class: "field", control_class: SIZES.fetch(options.fetch(:size, :md)))
      hint = options[:hint]
      hint_id = field_id(method, :hint) if hint
      error = options[:error] || error_for(method)
      error_id = field_id(method, :error) if error

      control = yield options.except(:label, :hint, :more, :error, :size).merge(
        autofocus: refused? || options[:error] ? first_error?(error) : options[:autofocus],
        class: @template.token_list(control_class, options[:class]),
        aria: {
          describedby: [ error_id, hint_id ].compact.join(" ").presence,
          invalid: (true if error)
        }.merge(options.fetch(:aria, {}))
      )

      parts = [
        (label(method, options[:label], class: "field-label") unless options[:label] == false),
        control,
        (@template.tag.p(hint, id: hint_id, class: "field-hint") if hint),
        (@template.render("ui/disclosure", title: options[:more].first) { options[:more].last } if options[:more]),
        (@template.tag.p(@template.safe_join([ @template.ui_icon(:alert), error ]), id: error_id, class: "field-error") if error)
      ].compact

      parts.one? ? control : @template.tag.div(@template.safe_join(parts), class: field_class)
    end

    def refused?
      object.respond_to?(:errors) && object.errors.attribute_names.excluding(:base).any?
    end

    # After a refusal it has the focus, and not the first field of the form.
    def first_error?(error)
      @focused = true if error && !@focused
    end

    def error_for(method)
      return unless object.respond_to?(:errors)

      [ method.to_s, method.to_s.delete_suffix("_id") ].uniq
        .flat_map { |attribute| object.errors.full_messages_for(attribute) }
        .to_sentence.presence
    end
end
