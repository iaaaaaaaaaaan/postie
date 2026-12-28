require "test_helper"
require "test_helpers/delivery_test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/queue_test_helper"

class Cause::AlertsTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper, ActionMailer::TestCase::ClearTestDeliveries
  include DeliveryTestHelper, EndpointTestHelper, QueueTestHelper

  setup do
    freeze_time
    @answer, @headers = 200, {}
    @endpoint = start_endpoint { [ @answer, @headers, [] ] }
    @destination = forward(url: @endpoint.url)
    @connection = connect_to(@destination)
    @user = users(:one)
  end

  test "the admins hear once that messages fail, however many do, and once that it is over" do
    @answer = 404
    receive 3
    travel 1.hour
    receive 2
    assert_equal [ [ [ @user.email_address ], "billing does not take what postie sends" ] ], mails

    @answer = 200
    send_all_again
    assert_equal "billing delivers again", mails.last.last
    assert_equal "5 messages that had failed arrived.", text_of_last_mail

    run_jobs_for 1.hour
    assert_equal 2, mails.size
  end

  test "an alert says what happened, what becomes of the messages, and leads to the row of the cause" do
    @answer = 404
    receive 1

    url = "http://example.com/projects/#{projects(:main).id}?cause_id=#{cause.id}#cause_#{cause.id}"
    assert_equal <<~TEXT.chomp, text_of_last_mail
      Nothing is at this URL. The route moved or is gone.

      postie keeps what fails for 30 days. After the repair, send it again with one press.

      Repair it in postie: #{url}
    TEXT
    choice = "http://example.com/projects/#{projects(:main).id}/destinations#alerts"
    assert_equal [ url, choice ], Nokogiri::HTML(last_mail.html_part.decoded).css("a").pluck("href")
  end

  test "each reason has words that say what a person can do" do
    keeps = "postie keeps what fails for 30 days."
    nothing = "There is nothing to repair in postie."
    small = stub_const(Transform, :LARGEST_EVENT, 1.kilobyte) { news_of(large_event) }

    assert_equal [
      "github to billing cannot send events this large",
      "The event is too large to transform. It has 2 KB, and a transform takes up to 1 KB.",
      "#{nothing} The page of the event downloads all of it.",
      "See it in postie"
    ], small
    assert_equal [
      "billing refuses postie's credential",
      "It refused postie's credentials.",
      "#{keeps} After the repair, send it again with one press.",
      "Repair it in postie"
    ], news_of(answered(401))
    assert_equal [
      "github to billing cannot send some events",
      "billing does not take one of its messages.",
      "#{keeps} After the repair, send it again with one press.",
      "Repair it in postie"
    ], news_of(answered(422))
    assert_equal [
      "github to billing ran out of memory",
      "The transform stopped because the server ran out of memory.",
      "#{keeps} Give its server more memory, and then send it again with one press.",
      "See it in postie"
    ], news_of(failed_with(:memory, Transform::OUT_OF_MEMORY))
    assert_equal [
      "billing was down too long",
      "postie gave up after 3 days.",
      "#{keeps} Send it again once billing answers.",
      "See it in postie"
    ], news_of(failed_with(:outage, Delivery::GAVE_UP))
  end

  test "an alert says what a chat means by its answer, and leaves the way to repair it to postie" do
    delivery = receive_event(sources(:github), { connect(sources(:github), "#deploys") => :failed }).deliveries.sole

    assert_equal [
      "#deploys does not take what postie sends",
      "Nothing is at this URL. Someone removed the webhook, or a part of the URL is wrong."
    ], news_of(delivery).first(2)
  end

  test "an alert has nothing of an event, of an answer or of a secret in it" do
    echo = start_endpoint { |request| [ @answer, {}, [ request.headers["authorization"], request.body ] ] }
    @destination.update!(url: echo.url, sign_in: "bearer", token: "secret-token")
    [ 401, 404, 422, 503 ].each do |answer|
      @answer = answer
      3.times { sources(:github).events.create!(body: { note: "private" }.to_json, headers: {}) }
      run_due_jobs
    end

    assert_equal 4, mails.size
    assert_no_match(/private|secret-token/, ActionMailer::Base.deliveries.map { |mail| mail.parts.map(&:decoded) }.join)
  end

  test "the admins hear that a destination is down, and for how long it was" do
    @answer = 503
    receive 4
    assert_equal "billing is down", mails.sole.last
    assert_match(<<~TEXT.chomp, text_of_last_mail)
      Its last answer was 503 Service Unavailable. postie tries it every 5 minutes, and sends what waits once it answers.

      There is nothing to repair in postie.
    TEXT

    travel 38.minutes
    @answer = 200
    run_jobs_for 2.minutes
    assert_equal 2, mails.size
    assert_equal "billing delivers again", mails.last.last
    assert_equal "It was down for 38 min. What waited goes out now.", text_of_last_mail
  end

  test "an outage that ends because nothing goes there any more says that, and not that messages arrive" do
    @answer = 503
    receive 3
    @connection.pause
    Cause.settle
    run_due_jobs

    assert_equal [ "billing is down", "Nothing is left to do for billing" ], mails.map(&:last)
    assert_equal "It was down, and no message goes there now.", text_of_last_mail
  end

  test "what postie gave up on during an outage is news of its own when it arrives, long after the outage" do
    @answer = 503
    receive 3
    travel 3.days + 1.hour
    run_due_jobs
    @answer = 200
    run_jobs_for 1.hour
    assert_equal [ "billing is down" ], mails.map(&:last), "some still wait for a person"

    send_all_again
    assert_equal "3 messages that had failed arrived.", text_of_last_mail
  end

  test "an outage is not what ended when a person lets go of the messages that postie gave up on" do
    failed_with :outage, Delivery::GAVE_UP
    run_due_jobs
    cause.update!(answered_at: Time.current)
    Delivery.failed.dismiss(by: @user)
    run_due_jobs

    assert_equal [ "billing was down too long", "Nothing is left to do for billing" ], mails.map(&:last)
    assert_equal "No message that failed waits there any more.", text_of_last_mail
  end

  test "an answer that postie could not keep is missing from the alert" do
    delivery = answered(404)
    Attempt.delete_all

    assert_match(/\Apostie keeps what fails/, news_of(delivery).second)
  end

  test "a destination that answers again and asks to wait does not deliver yet" do
    @answer = 503
    receive 3
    @answer, @headers = 429, { "retry-after" => "3600" }
    run_jobs_for 5.minutes

    assert_equal [ "billing is down", "billing answers again" ], mails.map(&:last)
    assert_equal "It was down for 5 min. It asked postie to wait, and gets what waited after that.", text_of_last_mail
  end

  test "without an answer, an alert does not say that nothing is to repair" do
    @destination.update!(url: "http://127.0.0.1:1/")
    receive 3

    assert_equal "billing is down", mails.sole.last
    assert_match(/\AThe request to the endpoint failed\. .* sends what waits once it answers\.\n\nSee it in postie: /,
      text_of_last_mail)
  end

  test "the text of a mail has names and words as they are, without the codes of HTML" do
    @destination.update!(name: "R&D's <ops>")
    @answer = 422
    receive 1

    assert_match(/\AR&D's <ops> does not take one of its messages\./, text_of_last_mail)
    assert_includes last_mail.html_part.decoded, "R&amp;D&#39;s &lt;ops&gt; does not take one of its messages."
  end

  test "a fault of postie at one cause keeps the news of no other" do
    [ "#one", "#two" ].each { |name| receive_event(sources(:github), { connect(sources(:github), name) => :failed }) }
    first, make = Cause.order(:id).first, Cause::News.method(:new)
    Cause::News.define_singleton_method(:new) { |cause| cause == first ? raise("a fault") : make.call(cause) }
    AlertJob.perform_now

    assert_equal [ "#two does not take what postie sends" ], mails.map(&:last)
  ensure
    Cause::News.singleton_class.remove_method :new
  end

  test "whoever still looks for what is gone hears that they can stop" do
    over = "Nothing is left to do for billing"
    @answer = 404

    receive 1
    Delivery.failed.dismiss(by: @user)
    run_due_jobs
    assert_equal over, mails.last.last

    receive 1
    @connection.update!(destination: forward(url: "#{@endpoint.url}/new"))
    run_due_jobs
    assert_equal over, mails.last.last
    assert_equal [ "moved", nil ], cause.then { |moved| [ moved.reason, moved.alerted_at ] }, "whoever moved it knows"
    assert_equal 4, mails.size
    assert_no_match(/could not tell/, capture_log { AlertJob.perform_now })
  end

  { destination: 404, source: 422 }.each do |thing, answer|
    test "people hear that it is over when somebody deletes the #{thing}" do
      @answer = answer
      receive 1

      @connection.public_send(thing).delete_later
      travel Deletable::TIME_TO_TAKE_BACK + 1.second
      Deletable.finish_deletions
      run_due_jobs
      assert_empty Cause.all
      assert_match(/\ANothing is left to do for /, mails.last.last)
      assert_equal 2, mails.size
    end
  end

  test "nobody hears of what is over before somebody could hear of it" do
    @answer = 404
    without_mail { receive 1 }
    assert_nil cause.alerted_at

    @answer = 200
    send_all_again
    assert_empty mails
  end

  test "what nobody could hear of comes once somebody can" do
    @answer = 404
    without_mail { receive 1 }
    assert_empty mails

    AlertJob.perform_now
    assert_equal 1, mails.size
  end

  test "a project whose admins cannot sign in tells nobody, and its causes stay untold" do
    @user.update_columns(deactivated_at: Time.current)
    @answer = 404
    receive 1

    assert_empty mails
    assert_nil cause.alerted_at
  end

  test "nobody hears of failures while all of them are on their way again" do
    @answer = 404
    without_mail { receive 1 }
    Delivery.failed.send_again(by: @user)

    assert_no_match(/could not tell/, capture_log { AlertJob.perform_now })
    assert_empty mails
  end

  test "nobody hears of failures at a destination that somebody deletes" do
    @answer = 404
    without_mail { receive 1 }
    @destination.delete_later
    AlertJob.perform_now

    assert_empty mails
  end

  test "only admins of the project hear of it, and with several projects an alert says which" do
    other = Project.create!(name: "Payments")
    add = ->(project, name, **attributes) {
      project.memberships.create!(user: User.create!(email_address: "#{name}@example.com"), **attributes)
    }
    add.call(projects(:main), "second", admin: true)
    add.call(projects(:main), "gone", admin: true).user.update_columns(deactivated_at: Time.current)
    add.call(other, "other", admin: true)
    other.memberships.create!(user: @user, admin: true)

    @answer = 404
    receive 1
    assert_equal [ @user.email_address, "second@example.com" ], mails.map { |to, _| to.sole }
    assert_equal [ "Main: billing does not take what postie sends" ], mails.map(&:last).uniq
    assert_empty Alert.all
  end

  private
    def connect_to(destination)
      Connection.create!(source: sources(:github), destination:, transform: Transform.starter("http"))
    end

    def receive(count)
      count.times { sources(:github).events.create!(body: "{}", headers: {}) }
      run_due_jobs
    end

    def send_all_again
      cause.check(by: @user)
      run_jobs_for 1.minute
    end

    def cause
      Cause.unsettled.order(:id).last
    end

    def mails
      ActionMailer::Base.deliveries.map { |mail| [ mail.to, mail.subject ] }
    end

    def last_mail
      ActionMailer::Base.deliveries.last
    end

    # Without the last lines, which say why it came by mail.
    def text_of_last_mail
      last_mail.text_part.decoded.gsub("\r\n", "\n")[/\A.*(?=\n\nAlerts come by mail because no channel is chosen)/m]
    end

    # The title, the sentences and the words of the link.
    def news_of(delivery)
      Cause::News.new(delivery.reload.cause).when_new.values_at(:title, :sentences, :link_text).flatten
    end

    def answered(status)
      @answer = status
      receive 1
      Delivery.last
    end

    def failed_with(reason, error)
      receive_event(sources(:github), { @connection => :queued }).deliveries.sole.tap do |delivery|
        delivery.send(:fail_for, reason, error)
      end
    end

    def large_event
      sources(:github).events.create!(headers: {}, body: %({"note":"#{"x" * (2.kilobytes - 11)}"}))
      run_due_jobs
      Delivery.last
    end
end
