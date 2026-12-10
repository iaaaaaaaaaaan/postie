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

  EVENT_COLUMNS = [
    { label: "Received", href: "?sort=received_at", sort: :descending },
    { label: "Status", href: "?sort=status" },
    { label: "Source" },
    { label: "Event" },
    { label: "Summary" }
  ].freeze

  def sample_nav
    [
      { label: "Events", href: components_explorer_path, icon: :events, current: current_page?(components_explorer_path) },
      { label: "Deliveries", href: "#", icon: :deliveries },
      { label: "Connections", href: "#", icon: :connections },
      { label: "Sources", href: "#", icon: :sources },
      { label: "Destinations", href: "#", icon: :destinations },
      { label: "Components", href: components_path, icon: :grid, current: current_page?(components_path) }
    ]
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
