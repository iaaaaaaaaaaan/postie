require "test_helper"

class Webhook::PasteTest < ActiveSupport::TestCase
  URL = "https://postie.example.com/hooks/abc"
  FORM = "application/x-www-form-urlencoded"

  test "a JSON body is what a sender posts with it" do
    webhook = read(%(  {"action": "opened", "number": 7}\n))

    assert_request webhook, body: %({"action": "opened", "number": 7}), headers: { "content-type" => "application/json" }
    assert_equal URL, webhook.url
  end

  test "the command that the waiting wire gives sends what it says" do
    webhook = read(%(curl -X POST '#{URL}' -H 'content-type: application/json' -d '{"hello":"postie"}'))

    assert_request webhook, body: %({"hello":"postie"}), headers: { "content-type" => "application/json" }
  end

  {
    "lines that go on with a backslash" => %(curl -X POST "#{URL}" \\\n  -H "X-GitHub-Event: push" \\\n  -H 'Content-Type: application/json' \\\n  -d '{\n  "ref": "refs/heads/main"\n}'),
    "a prompt in front" => %($ curl #{URL} -H 'X-GitHub-Event: push' -H 'Content-Type: application/json' -d '{\n  "ref": "refs/heads/main"\n}'),
    "the lines of Windows" => %(curl -X POST "#{URL}" ^\r\n  -H "X-GitHub-Event: push" ^\r\n  -H "Content-Type: application/json" ^\r\n  -d "{\\"ref\\": \\"refs/heads/main\\"}"),
    "the lines of PowerShell" => %(curl.exe -X POST "#{URL}" `\n  -H "X-GitHub-Event: push" `\n  -H "Content-Type: application/json" `\n  -d '{"ref": "refs/heads/main"}'),
    "the quotes that a browser copies" => %(curl '#{URL}' -H 'x-github-event: push' -H 'content-type: application/json' --data-raw $'{\\n  "ref": "refs/heads/main"\\n}'),
    "short options together" => %(curl -sSXPOST #{URL} -Hx-github-event:push --json '{\n  "ref": "refs/heads/main"\n}'),
    "a command after it" => %(curl #{URL} -H 'X-GitHub-Event: push' --json '{\n  "ref": "refs/heads/main"\n}' | jq . > answer.json)
  }.each do |way, command|
    test "a command written with #{way} sends its headers and its body" do
      webhook = read(command)

      assert_equal "push", webhook.headers["x-github-event"]
      assert_equal({ "ref" => "refs/heads/main" }, JSON.parse(webhook.body))
      assert_equal "application/json", webhook.headers["content-type"]
      assert_equal "POST", webhook.request_method
    end
  end

  test "data goes as a form unless the command says otherwise, as curl sends it" do
    assert_request read(%(curl #{URL} -d '{"a":1}')), body: %({"a":1}), headers: { "content-type" => FORM }
    assert_request read(%(curl #{URL} -d a=1 --data b=2 --data-urlencode 'note=caf\u00e9 & co' --data-urlencode =ada@example.com)), body: "a=1&b=2&note=caf%C3%A9%20%26%20co&ada%40example.com", headers: { "content-type" => FORM }
    assert_request read(%(curl #{URL} -H 'Content-Type: text/plain' -d 'Deploy 2.10 is done')), body: "Deploy 2.10 is done", headers: { "content-type" => "text/plain" }
  end

  test "the query of the URL comes along, and a GET puts the data in it" do
    webhook = read(%(curl '#{URL}?verify=1#top' -d '{}'))
    assert_equal [ "POST", "verify=1", "#{URL}?verify=1" ], [ webhook.request_method, webhook.query_string, webhook.url ]

    webhook = read(%(curl -G '#{URL}?verify=1' -d challenge=abc))
    assert_equal [ "GET", "verify=1&challenge=abc", "" ], [ webhook.request_method, webhook.query_string, webhook.body ]
  end

  test "headers that postie never keeps stay out, and a header can be sent empty or left out" do
    webhook = read(%(curl #{URL} -u ada:secret -H 'Authorization: Bearer abc' -b 'session=1' -H 'Cookie: session=1' -H 'X-Empty;' -H 'Content-Type:' -A 'Hookshot/1' -d '{}'))

    assert_request webhook, body: "{}", headers: { "user-agent" => "Hookshot/1", "x-empty" => "", "content-type" => FORM }
  end

  test "postie reads a command and runs nothing of it" do
    {
      %(curl #{URL} -d @payload.json) => "This command sends the file payload.json, which postie does not read. Paste what is in it instead.",
      %(curl #{URL} --json @-) => "This command sends what it reads from the terminal, which postie does not read. Paste what is in it instead.",
      %(curl #{URL} -H @headers.txt -d '{}') => "This command sends the file headers.txt, which postie does not read. Paste what is in it instead.",
      %(curl #{URL} -T event.json) => "This command sends the file event.json, which postie does not read. Paste what is in it instead.",
      %(curl #{URL} --data-urlencode 'ada@example.com') => "This command sends the file example.com, which postie does not read. Paste what is in it instead.",
      %(curl #{URL} -d @<(jq -c . event.json)) => "This command sends a file, which postie does not read. Paste what is in it instead.",
      %(curl #{URL} -d "$BODY") => "This command takes $BODY from the shell, which postie does not run. Write the value in its place.",
      %(curl #{URL} -H "X-Event: $(date)" -d '{}') => "This command takes $( from the shell, which postie does not run. Write the value in its place.",
      %(curl #{URL} -F 'file=@event.json') => "This command sends a form with files in it, which postie does not read. Paste the JSON that the sender sends.",
      %(curl -X POST #{URL}) => "This curl command sends no body. Paste one that sends JSON with -d or --json, or paste the JSON itself.",
      %(curl #{URL} -d '{"a":1}) => "A quote in this command has no end."
    }.each do |command, reason|
      assert_equal Webhook::Unreadable.new(422, reason), read(command), command
    end

    assert_equal "$BODY", read(%(curl #{URL} -H 'X-Note: $TOKEN' -d '$BODY')).body
    assert_equal "@literal", read(%(curl #{URL} --data-raw '@literal')).body
    assert_kind_of Webhook, read(%(curl #{URL} -H "Authorization: Bearer $TOKEN" -d '{}')), "postie keeps no authorization"
  end

  test "a byte that a $'' quote makes is sent when it is text in UTF-8" do
    assert_equal "note=caf\u00e9", read(%(curl #{URL} -d $'note=caf\\xc3\\xa9')).body

    [ %(curl #{URL} -H $'X-Note: a\\x00b' --json '{}'), %(curl #{URL} -H $'X-Note: \\u0000' --json '{}'), %(curl #{URL} -d $'note=caf\\xe9') ].each do |command|
      assert_equal Webhook::Unreadable.new(422, "This command has a null character, or a byte that is no text in UTF-8. Write the text itself."), read(command), command
    end
  end

  test "a paste that is neither says why" do
    {
      "" => "Paste a JSON body or a curl command first.",
      %({"action": "opened",}) => "That is not JSON: expected object key, got: '}' at line 1 column 21",
      %([1, 2) => "That is not JSON: expected ',' or ']' after array value at line 1 column 6",
      "Deploy is done" => "That is neither JSON nor a curl command.",
      "wget #{URL}" => "That is neither JSON nor a curl command."
    }.each do |text, reason|
      assert_equal Webhook::Unreadable.new(422, reason.end_with?(".") ? reason : "#{reason}."), read(text), text
    end

    assert_equal Webhook::Unreadable.new(413, "The paste is larger than 64 KB. A larger body has to come to the URL."), read(JSON.generate("a" * 64.kilobytes))
    assert_kind_of Webhook, read("[\r\n#{"1,\r\n" * 16_400}1\r\n]"), "a line break is one character"
  end

  private
    def read(text)
      Webhook::Paste.read(text, url: URL)
    end

    def assert_request(webhook, body:, headers:)
      assert_kind_of Webhook, webhook
      assert_equal [ "POST", body, { **headers, "content-length" => body.bytesize.to_s } ], [ webhook.request_method, webhook.body, webhook.headers ]
    end
end
