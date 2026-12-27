module Source::NextStep
  def next_step(refusal)
    if refusal&.passing&.positive?
      :let_in
    elsif refusal && waits_for_first_webhook? && another_sender_that_seems_to_check
      :change_kind
    elsif waits_for_first_webhook?
      :copy_url
    elsif signing_secret_made_at? && !sender_has_secret?
      :copy_secret
    end
  end

  def waits_for_first_webhook?
    last_from_sender.nil?
  end
end
