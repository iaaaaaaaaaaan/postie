# Action Mailbox keeps each mail in a file, and reads it in a job. Another container cannot read that file, and a mail whose job
# fails is lost, because the mail server thinks that postie has it. So postie reads a mail before it answers, as it does with a
# webhook, and uses only the controllers of Action Mailbox, which know the mail servers and what each of them sends.
ActiveSupport.on_load :action_mailbox_inbound_email do
  define_singleton_method(:create_and_extract_message_id!) { |source, **| ::InboundMail.receive(source) }
end

# The Mail gem writes a header that it cannot read to the standard error, and so to the log, with all that a stranger put in it.
Warning.extend(Module.new do
  def warn(message, ...)
    super unless message.start_with?("WARNING: Ignoring unparsable header")
  end
end)
