module Source::Intake
  Refusal = Data.define(:status, :reason)

  MISMATCH = "The signature did not match."
  SAMPLED_BY = "postie"

  # Returns an Event, a Refusal, or the UrlCheck that a check of the URL made.
  def receive(webhook)
    kind = checked_by(webhook)
    refusal = refusal_of(webhook) unless kind

    if kind
      answer_check webhook, kind
    elsif refusal
      keep webhook, refusal
      refusal
    else
      transaction { accept webhook }
    end
  end

  def sample(kind, forged: false)
    example = kind.sample
    headers = {
      "content-type" => "application/json",
      "content-length" => example.body.bytesize.to_s,
      "user-agent" => SAMPLED_BY,
      **example.headers
    }
    webhook = Webhook.new(headers:, body: example.body, sample: true)

    if checker && forged
      checker.signature.sign(webhook, checker.signature.new_secret)
    else
      signed(webhook)
    end
  end

  # Returns an Event, or a Refusal.
  def paste(text, by:)
    webhook = Webhook::Paste.read(text)

    if webhook.is_a?(Webhook::Unreadable)
      Refusal.new(webhook.status, webhook.reason)
    else
      transaction { accept signed(webhook), pasted_by: by }
    end
  end

  def let_in_refused_requests
    refused_requests.kept.passing.order(:id).ids.count { |id| let_in id }
  end

  def last_from_sender
    events.where(pasted_by_id: nil).where("events.headers ->> 'user-agent' IS DISTINCT FROM ?", SAMPLED_BY)
      .select(:id, :created_at, :headers, :signature_check, :old_secret_id).newest_first.first
  end

  # All refused bodies of a source can have GBs together, and other webhooks wait until this transaction ends.
  def recheck_refused_requests
    unsigned = refused_requests.unsigned
    unsigned.update_all(passes: checker.nil?)

    if checker
      unsigned.small.find_each(batch_size: 10) { |request| recheck request }
      RecheckRefusedRequestsJob.perform_later(id) if unsigned.large.exists?
    end
  end

  def recheck_large_refused_requests
    refused_requests.unsigned.large.find_each(batch_size: 1) { |request| recheck_with_latest_secret request }

    OpenPages.refresh :wire
  end

  private
    def signed(webhook)
      if checker
        checker.signature.sign(webhook, signing_secret)
      else
        webhook
      end
    end

    def refusal_of(webhook)
      refusal_of_method(webhook) || refusal_of_size(webhook) || refusal_of_check(webhook) ||
        refusal_of_body(webhook) || refusal_of_signature(webhook)
    end

    def refusal_of_method(webhook)
      Refusal.new(405, "Send the webhook with POST.") if webhook.request_method != "POST"
    end

    def refusal_of_size(webhook)
      if webhook.too_large?
        limit = Webhook::MAX_BODY_SIZE
        over = ActiveSupport::NumberHelper.number_to_human_size(webhook.size - limit)
        Refusal.new(413, "The body is #{over} over the limit of #{limit / 1.megabyte} MiB.")
      end
    end

    # An event would send the token of the check on.
    def refusal_of_check(webhook)
      kind = Source::Kind.checking(webhook)

      if kind
        title = kind.title
        Refusal.new(400, "This looks like #{title}'s check of the URL, which only an #{title} source answers.")
      end
    end

    def refusal_of_body(webhook)
      Refusal.new(webhook.reading.status, webhook.reading.reason) unless webhook.readable?
    end

    def refusal_of_signature(webhook)
      fault = signature_fault(webhook)
      Refusal.new(401, fault) if fault
    end

    def signature_fault(webhook)
      if checker
        checker.signature.flaw_in(webhook) || (MISMATCH unless signed_with_a_secret_that_works?(webhook))
      end
    end

    def signed_with_a_secret_that_works?(webhook)
      signed_with?(signing_secret, webhook) || old_secret_of(webhook).present?
    end

    def signed_with?(secret, webhook)
      checker.signature.signed?(webhook, secret)
    end

    def old_secret_of(webhook)
      retired_credentials.working.secrets.find { |old| signed_with?(old.signing_secret, webhook) }
    end

    # The lock makes a new secret wait, or this would miss it.
    def keep(webhook, refusal)
      with_lock("FOR NO KEY UPDATE", requires_new: true) do
        refused_requests.create!(
          **request_of(webhook),
          status: refusal.status,
          reason: refusal.reason,
          size: webhook.size,
          body: webhook.body,
          passes: refusal_of(webhook).nil?,
          check_of: Source::Kind.checking(webhook)&.key
        )
        refused_requests.newest_first.offset(RefusedRequest::KEPT).delete_all
      end
    rescue => error
      logger.error "A refused request of source #{id} was not kept: #{error.class}"
    end

    def request_of(webhook)
      {
        request_method: webhook.request_method,
        query_string: webhook.query_string,
        headers: webhook.headers,
        old_url_id: webhook.old_url_id
      }
    end

    def recheck_with_latest_secret(request)
      reload
      recheck request
    end

    def recheck(request)
      request.update!(passes: signature_fault(request.webhook).nil?)
    end

    def let_in(id)
      transaction do
        request = refused_requests.lock.find_by(id:)

        if request && refusal_of(request.webhook).nil?
          request.destroy!
          accept request.webhook, refused_at: request.created_at
        end
      end
    end

    def accept(webhook, refused_at: nil, pasted_by: nil)
      settle_kind webhook unless webhook.sample? || pasted_by
      start_check webhook

      attributes = {
        **request_of(webhook),
        **words_of(webhook),
        sender_id: delivery_id_of(webhook),
        signature_check:,
        old_secret_id: old_secret_id_of(webhook),
        refused_at:,
        pasted_by:
      }
      webhook.forget_payload
      raw_body = webhook.body unless webhook.reading.body == webhook.body

      events.create!(**attributes, reading: webhook.reading, raw_body:)
    end

    def words_of(webhook)
      kind = Source::Kind.of(webhook)
      { name: kind.event_name(webhook), topic: kind.topic(webhook), **kind.tells(webhook) }
    end

    # Anyone can add the header of another sender, because the signature does not cover it.
    def delivery_id_of(webhook)
      sender = checker || Source::Kind.of(webhook)
      sender.sender_id(webhook)
    end

    def old_secret_id_of(webhook)
      old_secret_of(webhook)&.id if checker && !signed_with?(signing_secret, webhook)
    end

    # This copy stays without a kind, as it was when it let the webhook in.
    def settle_kind(webhook)
      unsettled = Source.lock(Change::LOCK).find_by(id:, kind: nil) if kind.nil?

      if unsettled
        sender = Source::Kind.of(webhook)
        unsettled.name = sender.title if unsettled.name == Source::FIRST_NAME
        unsettled.kind = sender.key
        unsettled.save!(validate: false)
      end
    end

    # The lock waits for a person who turns the check on or off, or changes the sender.
    def start_check(webhook)
      if secret_waits? && signed_by_sender?(webhook)
        with_lock("FOR NO KEY UPDATE") do
          self.signature_check = signer.key if signed_by_sender?(webhook)
          save!(validate: false)
        end
      end
    end

    def signed_by_sender?(webhook)
      signature = signer&.signature
      signature.present? && signature.flaw_in(webhook).nil? && signature.signed?(webhook, signing_secret)
    end
end
