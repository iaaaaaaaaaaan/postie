module Source::Intake
  MISMATCH = "The signature did not match."
  SAMPLED_BY = "postie"
  LONGEST_TO_LET_IN = 20.seconds

  # Returns an Event, a Webhook::Refusal, or the UrlCheck that a check of the URL made.
  def receive(webhook)
    refusal = refusal_of(webhook)
    checking = Source::Kind.checking(webhook)

    if refusal
      keep webhook, refusal
      refusal
    elsif checking
      answer_check webhook, checking
    else
      transaction { accept webhook }
    end
  end

  def sample(kind)
    example = kind.sample
    headers = {
      "content-type" => "application/json",
      "content-length" => example.body.bytesize.to_s,
      "user-agent" => SAMPLED_BY,
      **example.headers
    }

    signed Webhook.new(headers:, body: example.body, sample: true)
  end

  # Returns an Event, or a Webhook::Refusal.
  def paste(text, by:)
    webhook = Webhook::Paste.read(text)

    if webhook.is_a?(Webhook::Refusal)
      webhook
    else
      transaction { accept signed(webhook), pasted_by: by }
    end
  end

  # A certificate that postie still cannot get takes up to 5 seconds each time.
  def let_in_refused_requests
    ends_at = LONGEST_TO_LET_IN.from_now
    refused_requests.passing.order(:id).ids.count { |id| ends_at.future? && let_in(id) }
  end

  def last_from_sender
    events.where(pasted_by_id: nil).where("events.headers ->> 'user-agent' IS DISTINCT FROM ?", SAMPLED_BY)
      .select(:id, :created_at, :headers, :signature_check, :old_secret_id).newest_first.first
  end

  # All refused bodies of a source can have GBs together, and other webhooks wait until this transaction ends.
  def recheck_refused_requests
    unsigned = refused_requests.unsigned
    unsigned.update_all(passes: !checks_signatures?)

    if checker
      unsigned.small.find_each(batch_size: 10) { |request| recheck request }
      RecheckRefusedRequestsJob.perform_later(id) if unsigned.large.exists?
    end
  end

  def recheck_large_refused_requests
    refused_requests.unsigned.large.find_each(batch_size: 1) { |request| recheck_with_latest_secret request }

    OpenPages.refresh { project }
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
      Webhook::Refusal.new(405, "Send the webhook with POST.") if webhook.request_method != "POST"
    end

    def refusal_of_size(webhook)
      if webhook.too_large?
        limit = Webhook::MAX_BODY_SIZE
        over = ActiveSupport::NumberHelper.number_to_human_size(webhook.size - limit)
        Webhook::Refusal.new(413, "The body is #{over} over the limit of #{limit / 1.megabyte} MiB.")
      end
    end

    def refusal_of_check(webhook)
      kind = another_sender_checking(webhook)

      if kind
        title = kind.title
        Webhook::Refusal.new(400, "This looks like #{title}'s check of the URL, which only an #{title} source answers.")
      end
    end

    def refusal_of_body(webhook)
      webhook.reading unless webhook.readable?
    end

    def refusal_of_signature(webhook)
      if needs_signature_of_amazon_sns?(webhook)
        Source::SnsSignature.new(webhook).refusal || refusal_of_account(webhook) unless webhook.sample?
      else
        fault = signature_fault(webhook)
        Webhook::Refusal.new(401, fault) if fault
      end
    end

    # Anybody can have a topic, and Amazon SNS signs for all of them.
    def refusal_of_account(webhook)
      account = Source::SnsTopic.new(webhook.fields["TopicArn"]).account
      settled = url_of(webhook).pick(:aws_account)

      if settled && account != settled
        reason = "It is from the AWS account #{account}, and this source takes messages from another account only."
        Webhook::Refusal.new(403, reason)
      end
    end

    # An old URL that still works keeps the account that it had.
    def url_of(webhook)
      if webhook.old_url_id
        retired_credentials.where(id: webhook.old_url_id)
      else
        Source.where(id:)
      end
    end

    def needs_signature_of_amazon_sns?(webhook)
      kind = sender || Source::Kind.checking(webhook) || Source::Kind.of(webhook)
      checker.nil? && kind.signs_with_certificate?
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
      with_lock do
        refused_requests.create!(
          **request_of(webhook),
          request_method: webhook.request_method,
          status: refusal.status,
          reason: refusal.reason,
          size: webhook.size,
          body: webhook.body,
          passes: !needs_signature_of_amazon_sns?(webhook) && refusal_of(webhook).nil?,
          check_of: Source::Kind.checking(webhook)&.key
        )
        refused_requests.newest_first.offset(RefusedRequest::KEPT).delete_all
      end
    rescue => error
      logger.error "A refused request of source #{id} was not kept: #{error.class}"
    end

    def request_of(webhook)
      {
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

    # The check comes before the transaction, because it can ask AWS for a certificate.
    def let_in(id)
      request = refused_requests.find_by(id:)
      refusal = refusal_of(request.webhook) if request

      if refusal
        request.update!(passes: false, **refusal.to_h)
        false
      elsif request
        transaction do
          still_there = refused_requests.where(id:).delete_all.positive?
          accept request.webhook, refused_at: request.created_at if still_there
        end
      end
    end

    def accept(webhook, refused_at: nil, pasted_by: nil)
      unless webhook.sample? || pasted_by
        settle_kind Source::Kind.of(webhook)
        settle_account webhook
      end
      start_check webhook

      attributes = {
        **request_of(webhook),
        **words_of(webhook),
        sender_id: delivery_id_of(webhook),
        signature_check: check_passed_by(webhook),
        old_secret_id: old_secret_id_of(webhook),
        refused_at:,
        pasted_by:
      }
      webhook.forget_payload
      reading = webhook.reading
      raw_body = webhook.body unless reading.body == webhook.body

      events.create!(**attributes, read_as: reading.read_as, body: reading.body, raw_body:)
    end

    def words_of(webhook)
      kind = sender_of(webhook)
      { name: kind.event_name(webhook), topic: kind.topic(webhook), **kind.tells(webhook) }
    end

    def delivery_id_of(webhook)
      kind = checker || sender_of(webhook)
      kind.sender_id(webhook)
    end

    def check_passed_by(webhook)
      if needs_signature_of_amazon_sns?(webhook)
        sender_of(webhook).key unless webhook.sample?
      else
        signature_check
      end
    end

    # Anyone can add the headers of another sender, because no signature covers them.
    def sender_of(webhook)
      if sender&.signs_with_certificate?
        sender
      else
        Source::Kind.of(webhook)
      end
    end

    def old_secret_id_of(webhook)
      old_secret_of(webhook)&.id if checker && !signed_with?(signing_secret, webhook)
    end

    # This copy stays without a kind, as it was when it let the webhook in.
    def settle_kind(sender)
      unsettled = Source.lock.find_by(id:, kind: nil) if kind.nil?

      if unsettled
        unsettled.name = sender.title if unsettled.name == Source::FIRST_NAME
        unsettled.kind = sender.key
        unsettled.save!(validate: false)
      end
    end

    # The first message decides, also of a subscription that postie confirmed long ago.
    def settle_account(webhook)
      if needs_signature_of_amazon_sns?(webhook)
        account = Source::SnsTopic.new(webhook.fields["TopicArn"]).account
        url_of(webhook).where(aws_account: nil).update_all(aws_account: account)
      end
    end

    # The lock waits for a person who turns the check on or off, or changes the sender.
    def start_check(webhook)
      if secret_waits? && signed_by_sender?(webhook)
        with_lock do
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
