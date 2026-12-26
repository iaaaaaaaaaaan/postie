# Runs a command that postie can end, and can afford to lose. Native code, such as a search in a long text, lets
# no other thread of Ruby run and looks at no Timeout, so only the end of its process stops it.
module SeparateProcess
  PIECE = 64.kilobytes

  # What the command writes for this input, and why no more came of it: "time", "size", "killed" when something else ended it
  # with SIGKILL, as Linux does when memory runs out, or "crash", which is also how a command ends that is done.
  #
  # The command gets no environment, so nothing of postie's, and no stderr, since an error of Ruby can quote what the process
  # works on, and stderr is in postie's log.
  #
  # It writes the input as the command reads it, and reads at the same time, so a command that never reads, or that writes before it
  # has read all, ends at the deadline too.
  #
  # A piece of the input or of the output is in the same string each time, so a long one leaves no garbage behind.
  def self.run(command, input, deadline:, max_output:)
    ends_at, input = now + deadline, input.b # A piece can end inside a character.
    output, fault, written, piece = "".b, "time", 0, "".b

    IO.popen(command, "r+b", err: File::NULL, unsetenv_others: true, rlimit_cpu: deadline + 1) do |process|
      process.close_write if input.empty?
      while (left = ends_at - now).positive? && (readable, writable = IO.select([ process ], written < input.bytesize ? [ process ] : [], nil, left))
        if writable.any?
          count = process.write_nonblock(piece.bytesplice(0.., input, written...[ written + PIECE, input.bytesize ].min), exception: false)
          written += count if count.is_a?(Integer)
          process.close_write if written == input.bytesize
        end
        next if readable.empty?

        break fault = "crash" unless (read = process.read_nonblock(PIECE, piece, exception: false))
        output << piece if read.is_a?(String)
        break fault = "size" if output.bytesize > max_output
      end
    rescue Errno::EPIPE
      fault = "crash"
    ensure
      Process.kill(:KILL, process.pid)
    end

    # A process that closed its output has ended, so this kill came after its own end.
    fault = "killed" if fault == "crash" && $?.termsig == Signal.list.fetch("KILL")
    [ output.force_encoding(Encoding::UTF_8), fault ]
  end

  def self.now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  private_class_method :now
end
