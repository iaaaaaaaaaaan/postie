# Runs a command that postie can end, and can afford to lose. Native code, such as a parser or a search in a long text, lets
# no other thread of Ruby run and looks at no Timeout, so only the end of its process stops it.
module SeparateProcess
  # A command that runs the script in Ruby with only these gems, and the ones that they need. ARGV has these files of app/models.
  # It starts in a tenth or two of a second.
  def self.ruby(script, gems:, libraries:, files:)
    gems = gems.dup
    gems.each { |name| gems.concat(Gem.loaded_specs.fetch(name).runtime_dependencies.map(&:name) & Gem.loaded_specs.keys - gems) }

    [
      { "GEM_HOME" => File::NULL, "GEM_PATH" => File::NULL }, # So a gem that is missing above is missing on every machine.
      RbConfig.ruby, "--disable-gems", "-EUTF-8", *gems.flat_map { Gem.loaded_specs.fetch(it).full_require_paths }.map { "-I#{it}" }, *libraries.map { "-r#{it}" },
      "-e", script, *files.map { Rails.root.join("app/models", it).to_s }
    ]
  end

  # What the command writes for this input, and why no more came of it: "time", "size" or "crash", which is also how a command
  # ends that is done.
  #
  # The command gets no environment, so nothing of postie's, and no stderr, since an error of Ruby can quote what the process
  # works on, and stderr is in postie's log.
  def self.run(command, input, deadline:, max_output:, cpu: deadline + 1)
    ends_at = now + deadline
    output, fault = "".b, "time"

    IO.popen(command, "r+b", err: File::NULL, unsetenv_others: true, rlimit_cpu: cpu) do |process|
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
