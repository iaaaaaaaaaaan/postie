# What a source does with a webhook: it makes an event of it, or refuses it and keeps the request.
module Source::Intake
  # What the sender gets instead of an event. postie keeps the reason with the request, so it has to stay true. The advice is what a
  # person can do about it now.
  Refusal = Data.define(:status, :reason, :advice) do
    def initialize(advice: nil, **) = super

    def words = [ reason, advice ].compact.join(" ")
  end

  # The user agent of a webhook that postie sends to itself.
  SAMPLED_BY = "postie"

  # Returns an Event, a Refusal, or the Answer to a check of the URL.
  def receive(webhook)
    if kind = checked_by(webhook)
      answer_check webhook, kind
    elsif refusal = refusal_of(webhook, at: Time.current)
      refusal.tap { keep webhook, refusal }
    else
      transaction { accept webhook }
    end
  end

  # Makes an event of an item that postie found itself. No request brought it, and postie wrote its JSON from an answer that
  # it read within its limits, so the brackets in its strings do not count. One that is still no JSON for postie is text.
  def add(item)
    json = Webhook::Reading.new("json", item.body)
    reading = json.json? ? json : Webhook::Reading.new("text", JSON.generate(item.body))

    accept Webhook.new(request_method: nil, query_string: nil, body: item.body, reading:), kind: sender
  end

  # A webhook as a sender of this kind sends it, signed with the secret of the source when it has one.
  def sample(kind, forged: false)
    example = kind.sample
    body = example.body
    headers = { "content-type" => "application/json", "content-length" => body.bytesize.to_s, "user-agent" => SAMPLED_BY, **example.headers }
    webhook = Webhook.new(url: hook_url, headers:, body:, sample: true)

    signing_secret ? signed(webhook, secret: forged ? SecureRandom.hex : signing_secret) : webhook
  end

  # Makes an event of what a person pasted, as it makes one of a webhook: a JSON body, or what a curl command sends. One
  # without a signature gets the signature of the source, as a sample does. postie keeps no paste that it refuses, and
  # answers no check of the URL with it. Returns the Event, or a Refusal that says why there is none.
  def paste(text, by:)
    case Webhook::Paste.read(text, url: hook_url)
    in Webhook::Unreadable(status:, reason:)
      Refusal.new(status, reason)
    in webhook
      webhook = signed(webhook) if signing_secret && webhook.headers[checker.signature.header].nil?

      if kind = checked_by(webhook)
        Refusal.new(400, "That is #{kind.title}'s check of the URL. postie answers it when #{kind.title} sends it, and makes no event of it.")
      else
        refusal_of(webhook, at: Time.current) || transaction { accept webhook, pasted_by: by }
      end
    end
  end

  # Makes events of the refused requests that pass now, oldest first. Returns how many.
  def let_in_refused_requests
    refused_requests.kept.passing.order(:id).ids.count { |id| let_in id }
  end

  # The newest event that its sender sent, and not postie for a person with a sample or a paste. What it came with, not its body.
  def last_from_sender
    events.where(pasted_by_id: nil).where("events.headers ->> 'user-agent' IS DISTINCT FROM ?", SAMPLED_BY)
      .select(:id, :created_at, :signature_check, :old_secret_id).newest_first.first
  end

  # Only a signature can turn out to be right later, or wrong.
  def recheck_refused_requests
    refused_requests.unsigned.find_each(batch_size: 10) do |request|
      request.update!(passes: signature_fault(request.webhook).nil?)
    end
  end

  private
    def hook_url
      Rails.application.routes.url_helpers.hook_url(token)
    end

    def signed(webhook, secret: signing_secret)
      webhook.with_header(checker.signature.header, checker.signature.write(webhook.body, url: webhook.url, secret:))
    end

    # Without at, the age of a signature does not count.
    def refusal_of(webhook, at: nil)
      if webhook.request_method != "POST"
        Refusal.new(405, unanswered_check(webhook) || "Send the webhook with POST.")
      elsif webhook.size > Webhook::MAX_BODY_SIZE
        over = ActiveSupport::NumberHelper.number_to_human_size(webhook.size - Webhook::MAX_BODY_SIZE)
        Refusal.new(413, "The body is #{over} over the limit of #{Webhook::MAX_BODY_SIZE / 1.megabyte} MiB.")
      # An event of it would send the secret or the token of the check on.
      elsif reason = unanswered_check(webhook)
        Refusal.new(400, reason)
      elsif webhook.reading in Webhook::Unreadable(status:, reason:)
        Refusal.new(status, reason)
      elsif fault = signature_fault(webhook, at:)
        Refusal.new(401, fault, (checker.secret_advice if signing_secret.nil?))
      end
    end

    def unanswered_check(webhook)
      kind = Source::Kind.checking(webhook)
      "This looks like #{kind.title}'s check of the URL, which only #{kind.with_article} source answers." if kind
    end

    def signature_fault(webhook, at: nil)
      return unless checker

      signature = checker.signature

      if signing_secret.nil?
        "postie had no secret to check #{signature.header} with."
      elsif webhook.headers[signature.header].blank?
        "The #{signature.header} header is missing."
      else
        fault = fault_with(signing_secret, webhook, at:)
        fault unless fault && old_secret_of(webhook, at:)
      end
    end

    def fault_with(secret, webhook, at: nil)
      signature = checker.signature
      signature.fault(webhook.headers[signature.header], webhook.body, secret:, urls: webhook.urls, at:)
    end

    # The old secret that the signature was made with, while it works.
    def old_secret_of(webhook, at: nil)
      retired_credentials.working.secrets.find { fault_with(it.signing_secret, webhook, at:).nil? }
    end

    # The webhook lets go of the fields of its body before the event is stored, which takes a while for a large one.
    def accept(webhook, kind: Source::Kind.of(webhook), refused_at: nil, pasted_by: nil)
      settle_kind webhook unless webhook.sample?
      attributes = {
        request_method: webhook.request_method, query_string: webhook.query_string, headers: webhook.headers_to_keep,
        name: kind.event_name(webhook), topic: kind.topic(webhook), sender_id: kind.sender_id(webhook),
        signature_check:, old_url_id: webhook.old_url_id, old_secret_id: (old_secret_of(webhook)&.id if checker && fault_with(signing_secret, webhook)),
        refused_at:, answer_status: kind.receipt.status, pasted_by:
      }
      webhook.forget_fields
      reading = webhook.reading

      events.create!(**attributes, reading:, raw_body: (webhook.body unless reading.body == webhook.body))
    end

    # The lock makes a new secret wait, so that no request is kept without a check against it. An error here must not change
    # the answer that the sender gets.
    def keep(webhook, refusal)
      with_lock("FOR NO KEY UPDATE", requires_new: true) do
        refused_requests.create!(
          status: refusal.status, reason: refusal.reason, request_method: webhook.request_method, url: webhook.url, old_url_id: webhook.old_url_id,
          query_string: webhook.query_string, headers: webhook.headers_to_keep, size: webhook.size, body: webhook.body,
          passes: refusal_of(webhook).nil?, check_of: Source::Kind.checking(webhook)&.key
        )
        refused_requests.newest_first.offset(RefusedRequest::KEPT).delete_all
      end
    rescue => error
      logger.error "A refused request of source #{id} was not kept: #{error.class}"
    end

    # The lock makes a second press wait, and then the request is gone.
    def let_in(id)
      transaction do
        request = refused_requests.lock.find_by(id:)

        if request && refusal_of(request.webhook).nil?
          request.destroy!
          accept request.webhook, refused_at: request.created_at
        end
      end
    end

    # A person need not say what sends to their first source. The first webhook that it accepts does, unless postie made it. The lock makes a second
    # one at the same time wait, and then it finds no source without a kind. This copy stays as it was when it let the
    # webhook in.
    def settle_kind(webhook)
      return if kind

      sender = Source::Kind.of(webhook)
      Source.lock(Change::LOCK).find_by(id:, kind: nil)&.tap do |source|
        source.assign_attributes(kind: sender.key, name: source.name == Source::FIRST_NAME ? sender.title : source.name)
        source.save!(validate: false) # A webhook is not refused over the setup of its source.
      end
    end
end
