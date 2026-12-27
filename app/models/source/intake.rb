# What a source does with a webhook: it makes an event of it, or refuses it and keeps the request.
module Source::Intake
  # What the sender gets instead of an event. postie keeps the reason with the request, so it has to stay true.
  Refusal = Data.define(:status, :reason)

  # The one reason to look for another secret.
  MISMATCH = "The signature did not match."

  # The user agent of a webhook that postie sends to itself.
  SAMPLED_BY = "postie"

  # Returns an Event, a Refusal, or the UrlCheck that a check of the URL made.
  def receive(webhook)
    if kind = checked_by(webhook)
      answer_check webhook, kind
    elsif refusal = refusal_of(webhook)
      refusal.tap { keep webhook, refusal }
    else
      transaction { accept webhook }
    end
  end

  # A webhook as a sender of this kind sends it, signed with the secret of the source when it has one.
  def sample(kind, forged: false)
    example = kind.sample
    body = example.body
    headers = { "content-type" => "application/json", "content-length" => body.bytesize.to_s, "user-agent" => SAMPLED_BY, **example.headers }
    webhook = Webhook.new(headers:, body:, sample: true)

    checker ? checker.signature.sign(webhook, forged ? checker.signature.new_secret : signing_secret) : webhook
  end

  # Makes an event of a JSON body that a person pasted, as it makes one of a webhook, with the signature of the source, as a
  # sample has. postie keeps no paste that it refuses. Returns the Event, or a Refusal that says why there is none.
  def paste(text, by:)
    case Webhook::Paste.read(text)
    in Webhook::Unreadable(status:, reason:)
      Refusal.new(status, reason)
    in webhook
      webhook = checker.signature.sign(webhook, signing_secret) if checker
      transaction { accept webhook, pasted_by: by }
    end
  end

  # Makes events of the refused requests that pass now, oldest first. Returns how many.
  def let_in_refused_requests
    refused_requests.kept.passing.order(:id).ids.count { |id| let_in id }
  end

  # The newest event that its sender sent, and not postie for a person with a sample or a paste. Without its body.
  def last_from_sender
    events.where(pasted_by_id: nil).where("events.headers ->> 'user-agent' IS DISTINCT FROM ?", SAMPLED_BY)
      .select(:id, :created_at, :headers, :signature_check, :old_secret_id).newest_first.first
  end

  # All refused bodies of a source can have GBs together, and other webhooks wait until this transaction ends.
  def recheck_refused_requests
    unsigned = refused_requests.unsigned
    unsigned.update_all(passes: checker.nil?)

    if checker
      unsigned.small.find_each(batch_size: 10) { recheck it }
      RecheckRefusedRequestsJob.perform_later(id) if unsigned.large.exists?
    end
  end

  def recheck_large_refused_requests
    refused_requests.unsigned.large.find_each(batch_size: 1) { recheck_with_latest_secret it }

    OpenPages.refresh :wire
  end

  private
    def refusal_of(webhook)
      if webhook.request_method != "POST"
        Refusal.new(405, "Send the webhook with POST.")
      elsif webhook.size > Webhook::MAX_BODY_SIZE
        over = ActiveSupport::NumberHelper.number_to_human_size(webhook.size - Webhook::MAX_BODY_SIZE)
        Refusal.new(413, "The body is #{over} over the limit of #{Webhook::MAX_BODY_SIZE / 1.megabyte} MiB.")
      # An event of it would send the token of the check on.
      elsif kind = Source::Kind.checking(webhook)
        Refusal.new(400, "This looks like #{kind.title}'s check of the URL, which only an #{kind.title} source answers.")
      elsif webhook.reading in Webhook::Unreadable(status:, reason:)
        Refusal.new(status, reason)
      elsif fault = signature_fault(webhook)
        Refusal.new(401, fault)
      end
    end

    def recheck_with_latest_secret(request)
      reload
      recheck request
    end

    def recheck(request)
      request.update!(passes: signature_fault(request.webhook).nil?)
    end

    def signature_fault(webhook)
      return unless checker

      checker.signature.flaw_in(webhook) || (MISMATCH unless signed_with?(signing_secret, webhook) || old_secret_of(webhook))
    end

    def signed_with?(secret, webhook) = checker.signature.signed?(webhook, secret)

    # The old secret that the signature was made with, while it works.
    def old_secret_of(webhook)
      retired_credentials.working.secrets.find { signed_with?(it.signing_secret, webhook) }
    end

    # The webhook lets go of the fields of its body before the event is stored, which takes a while for a large one. The id is
    # that of the sender whose signature it has, because the headers that name another one are not signed.
    def accept(webhook, refused_at: nil, pasted_by: nil)
      settle_kind webhook unless webhook.sample? || pasted_by
      start_check webhook
      kind = Source::Kind.of(webhook)
      attributes = {
        request_method: webhook.request_method, query_string: webhook.query_string, headers: webhook.headers,
        name: kind.event_name(webhook), topic: kind.topic(webhook), sender_id: (checker || kind).sender_id(webhook), **kind.tells(webhook),
        signature_check:, old_url_id: webhook.old_url_id, old_secret_id: (old_secret_of(webhook)&.id if checker && !signed_with?(signing_secret, webhook)),
        refused_at:, pasted_by:
      }
      webhook.forget_fields
      reading = webhook.reading

      events.create!(**attributes, reading:, raw_body: (webhook.body unless reading.body == webhook.body))
    end

    # The first webhook that is signed with the secret shows that the sender has it, so from then on each one needs it. Before, the
    # sender may have none, and postie takes what comes. The lock waits for a person who turns the check on or off, or changes the
    # sender.
    def start_check(webhook)
      return unless secret_waits? && signed_by_sender?(webhook)

      with_lock("FOR NO KEY UPDATE") do
        self.signature_check = signer.key if signed_by_sender?(webhook)
        save!(validate: false) # A webhook is not refused over the setup of its source.
      end
    end

    def signed_by_sender?(webhook)
      signature = signer&.signature
      signature.present? && signature.flaw_in(webhook).nil? && signature.signed?(webhook, signing_secret)
    end

    # The lock makes a new secret wait, so that no request is kept without a check against it. An error here must not change
    # the answer that the sender gets.
    def keep(webhook, refusal)
      with_lock("FOR NO KEY UPDATE", requires_new: true) do
        refused_requests.create!(
          status: refusal.status, reason: refusal.reason, request_method: webhook.request_method, old_url_id: webhook.old_url_id,
          query_string: webhook.query_string, headers: webhook.headers, size: webhook.size, body: webhook.body,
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

    # A person need not say what sends to their first source. The first webhook that it accepts does, unless postie made it or a
    # person pasted it. The lock makes a second one at the same time wait, and then it finds no source without a kind. This copy
    # stays as it was when it let the webhook in.
    def settle_kind(webhook)
      return if kind

      sender = Source::Kind.of(webhook)
      Source.lock(Change::LOCK).find_by(id:, kind: nil)&.tap do |source|
        source.assign_attributes(kind: sender.key, name: source.name == Source::FIRST_NAME ? sender.title : source.name)
        source.save!(validate: false) # A webhook is not refused over the setup of its source.
      end
    end
end
