# Runs a command that postie can end, and can afford to lose. Native code, such as a parser or a search in a long text, lets
# no other thread of Ruby run and looks at no Timeout, so only the end of its process stops it.
module SeparateProcess
  # What the command writes for this input, and why no more came of it: "time", "size" or "crash", which is also how a command
  # ends that is done.
  #
  # The command gets no environment, so nothing of postie's, and no stderr, since an error of Ruby can quote what the process
  # works on, and stderr is in postie's log.
  def self.run(command, input, deadline:, max_output:)
    ends_at = now + deadline
    output, fault = "".b, "time"

    IO.popen(command, "r+b", err: File::NULL, unsetenv_others: true, rlimit_cpu: deadline + 1) do |process|
      process.write input
      process.close_write
      while (left = ends_at - now).positive? && process.wait_readable(left)
        output << process.read_nonblock(64.kilobytes)
        break fault = "size" if output.bytesize > max_output
      end
    rescue EOFError, Errno::EPIPE
      fault = "crash"
    ensure
      Process.kill(:KILL, process.pid)
    end

    [ output.force_encoding(Encoding::UTF_8), fault ]
  end

  def self.now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  private_class_method :now
end
