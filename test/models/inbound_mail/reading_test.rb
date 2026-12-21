require "test_helper"
require "test_helpers/mail_test_helper"

class InboundMail::ReadingTest < ActiveSupport::TestCase
  include MailTestHelper

  setup { @source = mail_source }

  test "a mail that takes too long to read, or too much memory, is refused with its headers" do
    {
      "puts :started; $stdout.flush; nil while true" => "The mail is too much for postie to read.",
      "puts :started; $stdout.flush; Process.kill(:KILL, $$)" => "The mail is too much for postie to read.",
      "puts :started, ?a * 2_000_000" => "The mail is too much for postie to read.",
      "puts :started, %({\"headers\":{\"from\":\"a@b.c\"},\"content\":null,\"fault\":\"postie cannot read this mail.\",\"error\":\"NoMethodError\"})" => "postie cannot read this mail."
    }.each do |code, reason|
      log = capture_log { reading_with(code) { assert_equal reason, receive(@source, "a private note", Subject: "To #{@source.mail_address}").reason } }

      assert_match(/postie could not read a mail: \S/, log)
      assert_no_match(/private|#{@source.token}/, log)
    end

    killed = @source.refused_requests.newest_first.second
    assert_equal [ "To hidden@in.example.com", nil, "MAIL" ], [ killed.headers["subject"], killed.body, killed.request_method ]
  end

  test "the mail server sends a mail again when postie has no time to read it, or no process" do
    [ "sleep", "puts :started; $stdout.flush; sleep", "exit 1", "require %(no_such_gem)" ].each do |code|
      reading_with(code) { assert_raises(RuntimeError, match: /no time or no memory/) { receive(@source) } }
    end

    assert_empty @source.events
    assert_empty @source.refused_requests
  end

  test "the process says that postie cannot read a mail when the gem fails, and gives only the class of the error" do
    InboundMail::Content.define_singleton_method(:new) { |*| raise NoMethodError, "a private note" }
    output = StringIO.new
    InboundMail::Content.serve(StringIO.new(+"25\nSubject: a private note\r\nx"), output)

    assert_equal [ "started", { headers: { subject: "a private note" }, content: nil, fault: "postie cannot read this mail.", error: "NoMethodError" } ],
      [ output.string.lines.first.chomp, JSON.parse(output.string.lines.last, symbolize_names: true) ]
  ensure
    InboundMail::Content.singleton_class.remove_method(:new)
  end

  test "a mail for nobody is not read" do
    reading_with("sleep") { assert_empty InboundMail.receive(mail_to(@source, To: "team@example.com")) }
  end

  private
    def reading_with(code, &)
      stub_const(InboundMail::Reading, :CPU_LIMIT, 1) do
        stub_const(InboundMail::Reading, :TIME_LIMIT, code.end_with?("sleep") ? 1 : 20) do
          stub_const(InboundMail::Reading, :MAX_OUTPUT, 1.megabyte) do
            stub_const(InboundMail::Reading, :COMMAND, [ RbConfig.ruby, "--disable-gems", "-e", "$stdin.read; #{code}" ], &)
          end
        end
      end
    end
end
