# A URL that postie looks at for a source, because nothing there sends webhooks. Each new item there becomes an event.
class Watch < ApplicationRecord
  include Recorded, SignIn

  EVERY = 5..1.day.in_minutes.to_i
  LONGEST_WAIT = 6.hours

  belongs_to :source, autosave: true, validate: false
  has_many :looks
  has_many :seen_items, dependent: :delete_all

  encrypts :url
  records_changes of: :source, shows: %i[ every sign_in ], types: %i[ url items_path id_path ], hides: %i[ credentials ],
    skips: %i[ source_id etag last_modified looked_at next_look_at failures ]

  delegate :name, :name=, :name_changed?, to: :source

  include Nameable

  attribute :next_look_at, default: -> { Time.current }

  normalizes :url, with: ->(url) { url.strip.sub(/#.*\z/m, "") }
  normalizes :items_path, :id_path, with: ->(text) { text.strip.presence }

  validate :url_is_a_web_address
  validates :every, numericality: { only_integer: true, in: EVERY, message: "must be from #{EVERY.min} to #{EVERY.max}" }
  validates :items_path, :id_path, format: { with: Listing::Json::PATH, message: "must be names with dots between them, like data.deploys", allow_nil: true },
    length: { maximum: Listing::Json::LONGEST_PATH }

  before_update :start_over, if: :lists_something_else?

  after_update_commit -> { OpenPages.refresh(:wire) }, if: -> { saved_change_to_failures&.include?(0) } # It began to fail, or works again.

  scope :failing, -> { where(failures: 1..) }
  scope :due, -> { where(next_look_at: ..Time.current) }

  class << self
    def for_new_source(attributes = {})
      new(source: Source.new(kind: Source::Kind::WATCHED.key)).tap { it.assign_attributes(attributes) }
    end

    def look_at_due
      ActiveJob.perform_all_later(due.order(:next_look_at).ids.map { WatchJob.new(it) })
    end

    # Returns the Look, or nil when somebody else looks at the URL at this moment, or when it is not one of these watches. The
    # source is locked too, because an event needs it, and whoever deletes it would wait for the watch.
    def look_at(id)
      transaction { joins(:source).lock("FOR UPDATE OF watches SKIP LOCKED FOR KEY SHARE OF sources SKIP LOCKED").find_by(id:)&.look }
    end
  end

  def failing?
    failures.positive?
  end

  def paths?
    items_path.present? || id_path.present?
  end

  # What the URL lists is not what it listed, so the next look is a first one.
  def lists_something_else?
    url_changed? || items_path_changed? || id_path_changed?
  end

  # An undo and a deletion lock the source like this too. With a weaker lock, an undo would not see what this saves meanwhile.
  def change(attributes)
    in_turn(Change::LOCK) do
      assign_attributes(attributes)
      assign_attributes(next_look_at: Time.current, failures: 0) if changed?
      save
    end
  end

  # The change log knows the credentials one by one. It takes each for a secret, unless SignIn says that a form shows it.
  def setup_values
    { **super.except("credentials"), **credentials.compact_blank }
  end

  def side_of(name, value)
    if value.nil? then super
    elsif name == "url" then Change::Side.address(value)
    elsif name.in?(SHOWN) then Change::Side::TYPED
    else super
    end
  end

  # What is at the URL now, whatever postie knows already. Raises Unreadable.
  def listing
    listing_in Request.new(self, conditional: false).answer
  end

  # The items that postie has not seen yet.
  def unseen(items)
    seen = seen_items.where(key: items.map(&:key)).pluck(:key).to_set
    items.reject { seen.include?(it.key) }
  end

  # Looks at the URL, in the transaction of look_at. It saves everything or nothing, so an item is neither lost nor sent twice
  # when postie stops halfway, or when two workers want the same watch.
  def look
    answer = Request.new(self).answer
    note = answer.unchanged? ? "Nothing changed since the last check." : take_in(answer)

    update!(looked_at: Time.current, next_look_at: every.minutes.from_now, failures: 0)
    log(status: answer.status, passed: true, note:)
  rescue Unreadable => problem
    wait = [ every.minutes * 2**failures.clamp(..10), [ LONGEST_WAIT, every.minutes ].max ].min

    update!(next_look_at: [ wait, problem.retry_after ].compact.max.from_now, failures: failures + 1)
    log(status: problem.status, passed: false, note: problem.message)
  end

  # Makes an event of the newest item, for a person who wants to see one now. Returns nil when the URL lists nothing.
  def send_newest
    in_turn("FOR KEY SHARE") do
      items = listing.items

      items.first&.then do |item|
        remember [ item ], among: items
        source.add item
      end
    end
  end

  private
    def words_for(name, value)
      name == "sign_in" ? KINDS[value] : super
    end

    # Waits for a look that runs, or that one would note the items of the old URL for the new one. A deletion locks the source
    # before the watch, so this does too.
    def in_turn(lock, &)
      source.with_lock(lock) { with_lock(&) }
    end

    def listing_in(answer)
      Listing.of(answer.body, items_path:, id_path:)
    end

    # The first answer says what is there already, and none of it is new. Events come in the order in which things happened.
    def take_in(answer)
      listing = listing_in(answer)
      items = listing.items
      fresh = unseen(items).reverse

      remember fresh, among: items
      assign_attributes(etag: answer.etag, last_modified: answer.last_modified)
      fresh.each { source.add it } if looked_at

      [ looked_at ? note(fresh.size) : first_note(items.size), listing.remark ].compact.join(" ")
    end

    # An item that is still listed is never forgotten, or it would come back as a new one.
    def remember(fresh, among:)
      return if fresh.empty?

      seen_items.insert_all(fresh.map { { key: it.key } })
      seen_items.where.not(key: among.map(&:key)).order(id: :desc).offset(SeenItem::KEPT).delete_all
    end

    def first_note(found)
      found.zero? ? "Nothing is there yet. Each item that comes will be an event." : "Found #{found} #{"item".pluralize(found)}. postie will send only new ones."
    end

    def note(sent)
      case sent
      when 0 then "Nothing new."
      when 1 then "1 new item became an event."
      else "#{sent} new items became events."
      end
    end

    def log(**look)
      looks.create!(look).tap { looks.newest_first.offset(Look::KEPT).delete_all }
    end

    def start_over
      assign_attributes(looked_at: nil, etag: nil, last_modified: nil)
      seen_items.delete_all
    end

    def url_is_a_web_address
      uri = URI.parse(url.to_s)

      if !uri.is_a?(URI::HTTP) || uri.hostname.blank?
        errors.add(:url, "must start with https:// or http://")
      elsif uri.userinfo
        errors.add(:url, "must not have a user and a password. Pick how postie signs in instead")
      end
    rescue URI::InvalidURIError
      errors.add(:url, "must be a web address, with %20 for a space")
    end
end
