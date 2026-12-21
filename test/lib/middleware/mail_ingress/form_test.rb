require "test_helper"

class MailIngress::FormTest < ActiveSupport::TestCase
  # An input that gives at most so many bytes at a time, as a slow sender can, and that can go back, as Puma's can.
  Trickle = Struct.new(:io, :most) do
    def read(length, buffer = nil) = io.read([ length, most ].min, buffer)
    def seek(...) = io.seek(...)
    def pos = io.pos
  end

  PARTS = ->(*fields) { fields.map { "--b\r\nContent-Disposition: form-data; #{it}" }.join("\r\n") }
  BOUNDARY = "----a-boundary-42"

  test "a form reads as it does at once, in pieces of any size" do
    forms.each do |form, boundary|
      expected = at_once(form, boundary)
      sizes = [ 1, 2, 3, 7, 64.kilobytes ]
      sizes += [ -1, 0, 1 ].map { "\r\n--#{boundary}".bytesize + it } if boundary

      sizes.each { assert_equal expected, read(form, boundary, it), [ form.byteslice(0, 80), boundary, it ].inspect }
    end
  end

  test "a form reads up to its limit" do
    assert_equal({ "token" => "abcd" }, read("token=abcdefgh", nil, 3, limit: 10))
    parts = "--b\r\nContent-Disposition: form-data; name=body-mime\r\n\r\nSubject: Hi"
    assert_equal({ "body-mime" => "Subject" }, read(parts, "b", 7, limit: parts.index(":", 50)))
  end

  test "postie reads a mail again from a file when the input cannot go back" do
    once = Struct.new(:io) { def read(...) = io.read(...) }

    forms.first(3).each do |form, boundary|
      reader = MailIngress::Form.new(64.megabytes, boundary)
      reader.read once.new(StringIO.new(form.b))
      assert_equal at_once(form, boundary), reader.pairs(mail: true).to_h
    ensure
      reader.close
    end
  end

  test "a part whose head is longer than any service writes is no field" do
    form = "--b\r\nContent-Disposition: form-data; name=\"token\"; x=\"#{"x" * 5000}\"\r\n\r\nt\r\n--b\r\nContent-Disposition: form-data; name=\"signature\"\r\n\r\ns\r\n--b--"

    assert_equal({ "signature" => "s" }, read(form, "b", 64.kilobytes))
  end

  test "the fields come a piece at a time in the order of their names, for a signature" do
    form = MailIngress::Form.new(1.megabyte)
    form.read StringIO.new("token=t&body-mime=#{"m" * 100.kilobytes}&recipient=r&body-mime=#{"n" * 150.kilobytes}")
    pieces = []
    form.each_piece_by_name { pieces << it.dup }

    assert_equal [ "body-mime", "n" * 64.kilobytes, "n" * 64.kilobytes, "n" * 22.kilobytes, "recipient", "r", "token", "t" ], pieces
    assert_equal [ "recipient", "token" ], form.pairs(mail: false).map(&:first).sort
  ensure
    form.close
  end

  private
    def forms
      long = "Subject: Hi\r\n\r\n#{"Tr\xC3\xA8s bien %41 +\r\n--a\r\n" * 12_000}".b

      [
        "recipient=a%40example.com&timestamp=1&token=t&signature=s&body-mime=Subject%3A+Hi%0D%0A%0D%0ATr%C3%A8s+bien",
        "body-mime=%4", "body-mime=%", "body-mime=%%41%4G%zz+%2B%", "body-mime=caf%E9&subject=Caf%E9&X-List[a=x", "body-mime=\xFF\xFE=".b,
        "token=a&token=b", "token=short&token=#{"x" * 4097}", "token=#{"x" * 4096}", "&&=x&a&body-mime&body-mime=1=2&token=", "noequals", "", "=",
        "body-mime=#{"%41" * 70_000}&token=#{"%42" * 1000}", "body-mime=#{CGI.escape(long)}",
        "#{"a=b&" * 4100}token=late", "#{"token=x&" * 4095}body-mime=rest&token=y",
        [ PARTS["name=\"body-mime\"\r\n\r\n#{long}", "name=\"token\"\r\n\r\nt", "name=\"signature\"\r\nContent-Type: text/plain\r\n\r\ns\r\n--b--\r\n"], "b" ],
        [ PARTS["name=\"token\"\r\n\r\n", "name=token\r\n\r\n\r\n--b--\r\n"], "b" ],
        [ PARTS["name=\"token\"\r\n\r\n--b--\r\n"], "b" ],
        [ PARTS["name=\"body-mime\"\r\n\r\nabc"], "b" ],
        [ PARTS["name=\"body-mime\"\r\n\r\nx\r\n--bcd\r\nmore\r\n\r\nstill", "name=\"token\"\r\n\r\nt\r\n--b--"], "b" ],
        [ "name=\"token\"\r\n\r\npre\r\n#{PARTS["name=\"signature\"\r\n\r\ns\r\n--b--\r\nname=\"recipient\"\r\n\r\nepilogue"]}", "b" ],
        [ PARTS["filename=\"a.eml\"; name=\"email\"\r\n\r\n\xE9\r\n".b, "name=\"email\"\r\n\r\nsecond\r\n--b--"], "b" ],
        [ PARTS["\r\n\r\nno name", "name=\"envelope\"\r\n\r\n{}\r\n--b--"], "b" ],
        [ PARTS[*[ "name=\"x\"\r\n\r\ny" ] * 4100, "name=\"token\"\r\n\r\nlate\r\n--b--"], "b" ],
        [ PARTS["name=\"body-mime\"\r\n\r\n#{long}\r\n--b--"].gsub("--b", "--#{BOUNDARY}"), BOUNDARY ],
        [ "--b\r\n\r\n\r\n--b\r\n--b\r\nContent-Disposition: form-data; name=\"token\"\r\n\r\nt\r\n--b--", "b" ],
        [ "", "b" ], [ "--b--", "b" ], [ PARTS["name=\"token\"\r\n\r\nt\r\n--b--"], "" ]
      ].map { Array(it) }
    end

    def read(form, boundary, most, limit: 64.megabytes)
      reader = MailIngress::Form.new(limit, boundary)
      reader.read Trickle.new(StringIO.new(form.b), most)
      reader.pairs(mail: true).to_h
    ensure
      reader.close
    end

    # As postie read a form before, all of it at once.
    def at_once(form, boundary)
      fields =
        if boundary
          "\r\n#{form}".b.split("\r\n--#{boundary}", MailIngress::MOST_FIELDS).filter_map do |part|
            head, value = part.split("\r\n\r\n", 2)
            [ head[/\bname="?([\w-]+)/n, 1], value.force_encoding(Encoding::UTF_8) ] if value
          end
        else
          form.b.split("&", MailIngress::MOST_FIELDS).filter_map do |field|
            name, value = field.split("=", 2)
            [ name, CGI.unescape(value) ] if value
          end
        end

      fields.select { |name, value| MailIngress::MAILS.include?(name) || MailIngress::FIELDS.include?(name) && value.bytesize <= MailIngress::LONGEST_FIELD }.to_h
    end
end
