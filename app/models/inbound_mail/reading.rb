# What a mail says: its headers as a person reads them, and its content as the JSON of its event, or the fault that keeps postie from
# reading it.
#
# A stranger wrote the mail. The Mail gem can take minutes for one header, and no count of what is in it tells. So a process of its own
# reads it, with an end: InboundMail::Content.
class InboundMail::Reading < Data.define(:headers, :content, :fault)
  CPU_LIMIT = 5 # seconds. An honest mail of 10 MiB takes less than one.
  TIME_LIMIT = 20 # seconds, when the server has no CPU to give
  MAX_OUTPUT = 16.megabytes
  COMMAND = SeparateProcess.ruby(
    "class Watch; class Listing; end; end; class InboundMail; end; ARGV.each { require it }; InboundMail::Content.serve($stdin, $stdout)",
    gems: %w[ json mail loofah activesupport ],
    libraries: %w[
      rubygems json strscan time mail loofah active_support active_support/core_ext/object/blank active_support/core_ext/object/inclusion
      active_support/core_ext/string/filters active_support/core_ext/enumerable active_support/core_ext/array/access active_support/core_ext/numeric/bytes
    ],
    files: %w[ watch/listing/entry watch/listing/entry/html inbound_mail/head inbound_mail/text inbound_mail/leaf inbound_mail/content ]
  )

  # Raises when the server has no time or no memory for the process. The mail server sends the mail again then.
  def self.of(head, body)
    lines = head.to_s
    input = String.new("#{lines.bytesize}\n", capacity: 32 + lines.bytesize + body.bytesize, encoding: Encoding::BINARY) << lines << body
    output, ending = SeparateProcess.run(COMMAND, input, deadline: TIME_LIMIT, max_output: MAX_OUTPUT, cpu: CPU_LIMIT)
    input.clear # a copy of the mail, which Ruby would keep until it collects old garbage
    started, read = output.lines.select { it.end_with?("\n") }

    if read
      JSON.parse(read, symbolize_names: true) => { headers:, content:, fault:, error: }
      Rails.logger.error "postie could not read a mail: #{error}" if error
      new(headers: headers.stringify_keys, content:, fault:)
    elsif started && ending != "time"
      Rails.logger.error "postie could not read a mail: the process that reads it ended early (#{ending})"
      new(headers: head.to_h { InboundMail::Text.utf8(it) }, content: nil, fault: "The mail is too much for postie to read.")
    else
      raise "postie had no time or no memory to read a mail (#{ending})"
    end
  end
end
