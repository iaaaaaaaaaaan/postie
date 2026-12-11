require "test_helper"

class MailDeliveryJobTest < ActiveJob::TestCase
  class FailingMailer < ApplicationMailer
    def letter(error)
      raise error.constantize, "failed"
    end
  end

  %w[ Errno::ECONNREFUSED SocketError Net::OpenTimeout EOFError Net::SMTPServerBusy ].each do |error|
    test "a mail that fails with #{error} is sent again" do
      FailingMailer.letter(error).deliver_later
      perform_enqueued_jobs

      assert_enqueued_jobs 1
    end
  end

  test "a mail is sent again up to 7 times, for more than an hour" do
    freeze_time
    FailingMailer.letter("Net::SMTPServerBusy").deliver_later

    waits = 7.times.map do
      perform_enqueued_jobs
      enqueued_jobs.sole[:at] - Time.current.to_f
    end
    assert_operator waits.sum, :>, 1.hour

    assert_raises(Net::SMTPServerBusy) { perform_enqueued_jobs }
    assert_no_enqueued_jobs
  end

  test "a mail that the server refuses is not sent again" do
    FailingMailer.letter("Net::SMTPFatalError").deliver_later

    assert_raises(Net::SMTPFatalError) { perform_enqueued_jobs }
    assert_no_enqueued_jobs
  end
end
