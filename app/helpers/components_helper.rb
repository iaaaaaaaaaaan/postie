module ComponentsHelper
  SAMPLE_EVENTS = [
    [ "16:17:20.682", :delivered, "github", "push", "3 commits pushed to main", { ref: "refs/heads/main", commits: 3, pusher: "octocat" } ],
    [ "16:16:58.114", :failed, "sentry", "issue.created", "TypeError: Cannot read properties of undefined (reading 'channel') in DeliveryWorker#perform at app/workers/delivery_worker.js:42", { level: "error", project: "web", culprit: "DeliveryWorker#perform" } ],
    [ "16:16:41.903", :delivered, "stripe", "invoice.paid", "Invoice in_0042 paid, 120.00 USD", { id: "in_0042", amount_paid: 12000, currency: "usd" } ],
    [ "16:15:07.250", :skipped, "github", "ping", "No connection matches ping", { zen: "Keep it logically awesome.", hook_id: 109948940 } ],
    [ "16:14:33.018", :delivered, "vercel", "deployment.succeeded", "web deployed to production", { target: "production", name: "web" } ],
    [ "16:12:49.771", :delivered, "github", "pull_request.opened", "#118 Retry failed deliveries with backoff", { action: "opened", number: 118 } ],
    [ "16:11:02.406", :failed, "stripe", "charge.failed", "Slack returned channel_not_found for #billing-alerts", { id: "ch_0107", failure_code: "card_declined" } ],
    [ "16:09:55.639", :delivered, "sentry", "issue.resolved", "TimeoutError in SyncJob resolved", { project: "api", status: "resolved" } ],
    [ "16:08:14.285", :delivered, "github", "release.published", "v1.4.0 published", { tag_name: "v1.4.0", prerelease: false } ],
    [ "16:07:30.957", :skipped, "vercel", "deployment.created", "Preview deployments are off for this connection", { target: "preview", name: "docs" } ],
    [ "16:05:21.340", :delivered, "github", "push", "1 commit pushed to main", { ref: "refs/heads/main", commits: 1, pusher: "octocat" } ],
    [ "16:03:46.822", :delivered, "stripe", "invoice.paid", "Invoice in_0041 paid, 80.00 USD", { id: "in_0041", amount_paid: 8000, currency: "usd" } ]
  ].map.with_index(1) do |(time, status, source, name, summary, payload), number|
    { id: format("evt_%04d", number), received_at: "Dec 10, #{time}", status:, source:, name:, summary:, payload: }
  end.freeze

  SAMPLE_BARS = [
    14, 11, 18, 22, 16, 9, 12, 15, 48, 96, 31, 20, 17, 24, 19, 13, 8, 6, 5, 4, 3, 4, 6, 5,
    7, 9, 8, 12, 10, 14, 13, 62, 18, 21, 25, 23, 19, 27, 30, 22, 26, 71, 34, 28, 24, 29, 33, 27
  ].map.with_index do |value, index|
    minutes = (17 * 60 + index * 30) % (24 * 60)
    { label: format("%02d:%02d", *minutes.divmod(60)), value: }
  end.freeze

  SAMPLE_HOURS = {
    "A quiet hour" => [ [ 0, 0, 0 ] ] * 12,
    "Every delivery arrived" => [ 3, 5, 2, 8, 6, 4, 7, 9, 5, 3, 6, 4 ].map { |delivered| [ delivered, 0, 0 ] },
    "Deliveries started to fail" => [ [ 4, 0, 1 ], [ 6, 0, 0 ], [ 5, 0, 2 ], [ 7, 0, 0 ], [ 3, 2, 0 ], [ 1, 5, 0 ], *[ [ 0, 6, 1 ] ] * 6 ]
  }.transform_values { |bars| bars.map { |bar| Wire::Strip::Bar.new(*bar) } }.freeze

  # When to use which button, with samples in both sizes. The last word on something is never small.
  BUTTON_USES = {
    primary: [ "What to do now. A screen has one or none, and an open dialog can have one more.", [ "Save" ], [ "Save" ] ],
    secondary: [ "What else there is to do here. Alone, it still looks like a button.", [ "Edit" ], [ "All events" ] ],
    ghost: [ "What a person seldom wants, or the way out. It is always beside another button.", [ "Changes", "Delete" ], [ "Got it" ] ],
    danger: [ "The last word on what nobody can take back. It is always in a dialog.", [ "Delete connection" ], [] ]
  }.freeze

  ICON_BUTTON_USES = {
    ghost: [ "What everybody knows without a word. Its name is in the tooltip and for a screen reader.", { more: "More", close: "Close", plus: "Add" } ],
    secondary: [ "The same, beside a field or a button with a border.", { download: "Download", copy: "Copy" } ]
  }.freeze

  BUTTON_ICON_USES = { plus: "New connection", copy: "Copy", download: "Download", destinations: "Send test" }.freeze

  STATE_USES = {
    loud: "It is broken, and stays so until a person does something.",
    soft: "It waits for a person, or for another try.",
    calm: "It went well, waits its turn or is simply so. Nobody has to do anything."
  }.freeze

  # Every kind of field in both sizes, with what a filled one has in it.
  FIELD_KINDS = {
    md: {
      "Text" => [ :text_field, "ledger" ],
      "Number" => [ :number_field, 10, { placeholder: "No limit" } ],
      "Password" => [ :password_field, "whsec_sample", { autocomplete: "off" } ],
      "Search" => [ :search_field, "push", { placeholder: "Find in events" } ],
      "Select" => [ :select, "github" ],
      "Text of many lines" => [ :textarea, "Restart the worker" ],
      "Code" => [ :textarea, "return null", { class: "input-code" } ],
      "Checkbox" => [ :checkbox, true ],
      "Switch" => [ :switch, true ]
    },
    sm: {
      "Text" => [ :text_field, "Push", { placeholder: "Case 1" } ],
      "Value" => [ :text_field, "acme/", { placeholder: "value", class: "input-code" } ],
      "Number" => [ :number_field, 7, { class: "input-code" } ],
      "Search" => [ :search_field, "name", { placeholder: "Search fields" } ],
      "Select" => [ :select, "is not" ]
    }
  }.freeze

  FIELD_STATES = {
    "Empty" => { empty: true },
    "Filled" => {},
    "Focused" => {},
    "Wrong" => { aria: { invalid: true } },
    "Off" => { disabled: true },
    "Read only" => { readonly: true }
  }.freeze

  EVENT_COLUMNS = [
    { label: "Received", href: "?sort=received_at", sort: :descending },
    { label: "Status", href: "?sort=status" },
    { label: "Source" },
    { label: "Event" },
    { label: "Summary" }
  ].freeze

  def sample_nav
    [
      { label: "Events", href: components_explorer_path, icon: :wire, live: "1,018 in 24 hours", current: current_page?(components_explorer_path) },
      { label: "Connections", short: "Connect", href: "#", icon: :connections, live: "1 of 4 failing", tone: :danger },
      { label: "Destinations", short: "Targets", href: "#", icon: :destinations, live: "3 destinations" },
      { label: "Sources", href: "#", icon: :sources, live: "4 sources" },
      { label: "Components", short: "Parts", href: components_path, icon: :grid, current: current_page?(components_path) },
      { label: "Your account", short: "Account", href: "#", icon: :person, live: "demo@example.com", foot: true }
    ]
  end

  def sample_needs
    [ { label: "stripe to #billing-alerts", href: "#", count: "3 failed", tone: :danger, icon: :x_circle } ]
  end

  def sample_filters
    safe_join([
      render("ui/menu", title: "All sources", items: sample_menu_items("All sources", "github", "sentry", "stripe", "vercel")),
      render("ui/menu", title: "All destinations", items: sample_menu_items("All destinations", "#deploys", "#incidents", "#billing-alerts")),
      render("ui/menu", title: "24 hours", align: :end, items: sample_menu_items("Last 24 hours", "Last 7 days", "Last 30 days"))
    ])
  end

  def sample_menu_items(checked, *others)
    [ { label: checked, href: "#", checked: true }, *others.map { |label| { label:, href: "#" } } ]
  end

  # A select, a checkbox and a switch have no state to read only.
  def sample_field(form, control, value, state, empty: false, **options)
    name = [ control, options[:size], options[:class], state ].compact.join("_").parameterize(separator: "_")

    case control
    when :select
      form.select name, [ value ], { label: state, include_blank: "Pick one", selected: (value unless empty) }, options unless options[:readonly]
    when :checkbox, :switch
      label = { "Empty" => "Not chosen", "Filled" => "Chosen" }.fetch(state, state)
      form.public_send control, name, label:, checked: !empty && !options.dig(:aria, :invalid), **options unless options[:readonly]
    else
      form.public_send control, name, label: state, value: (value unless empty), **options
    end
  end

  def sample_attributes(event)
    {
      "event.id" => event[:id],
      "event.name" => event[:name],
      "received_at" => event[:received_at],
      "source" => link_to(event[:source], "#"),
      "destination" => "#deploys",
      "delivery.attempts" => event[:status] == :failed ? 3 : 1
    }
  end
end
