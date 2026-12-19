# SPDX-License-Identifier: GPL-3.0-or-later
# Run with Homebrew's portable Ruby inside a macOS guest.
require 'fiddle'
require 'socket'
require 'tempfile'

int = Fiddle::TYPE_INT
sync = Fiddle::Function.new(Fiddle::Handle::DEFAULT['fdatasync'], [int], int)
Tempfile.create('datasync') do |file|
  file.write('ok')
  file.flush
  raise 'fdatasync' unless sync.call(file.fileno).zero?
end
raise 'bad descriptor' unless sync.call(-1) == -1 && Fiddle.last_error == Errno::EBADF::Errno

profile = <<~SB
  (version 1)
  (allow default)
  (deny file-read* (literal "/private/etc/hosts"))
  (deny file-write* (literal "/dev/null"))
  (deny network*)
  (deny mach-lookup)
  (allow mach-lookup (global-name "org.example.allowed"))
  (deny process-exec (literal "/bin/echo"))
SB

lookup = <<~'RUBY'
  require 'fiddle'
  lib = Fiddle::Handle::DEFAULT
  i = Fiddle::TYPE_INT
  p = Fiddle::TYPE_VOIDP
  port = Fiddle::Pointer.new(lib['bootstrap_port'])[0, 4].unpack1('L')
  exit 77 if port.zero?
  lookup = Fiddle::Function.new(lib['bootstrap_look_up'], [i, p, p], i)
  result = lookup.call(port, 'com.apple.cfprefsd.daemon', [0].pack('L'))
  puts result
RUBY
bootstrap = lambda do |*args|
  answer = IO.popen([*args, RbConfig.ruby, '-e', lookup], &:read)
  return nil if $?.exitstatus == 77
  raise 'bootstrap probe failed' unless $?.success?
  Integer(answer)
end
control = bootstrap.call
if control.nil?
  warn 'No bootstrap port in standalone guest. Live launchd check skipped.'
else
  raise 'bootstrap control unavailable' unless control.zero?
  denied = bootstrap.call('/usr/bin/sandbox-exec', '-p', profile)
  raise 'bootstrap lookup allowed' unless [1100, 1102].include?(denied)
end

child = <<~'RUBY'
  require 'fiddle'
  require 'socket'
  def denied
    yield
    raise 'unexpected success'
  rescue Errno::EPERM, Errno::EACCES
  end
  i = Fiddle::TYPE_INT
  p = Fiddle::TYPE_VOIDP
  check = Fiddle::Function.new(Fiddle::Handle::DEFAULT['sandbox_check'],
                               [i, p, i, Fiddle::TYPE_VARIADIC], i)
  raise 'Mach allow' unless check.call(Process.pid, 'mach-lookup', 2, p, 'org.example.allowed') == 0
  raise 'Mach deny' unless check.call(Process.pid, 'mach-lookup', 2, p, 'org.example.denied') == 1
  raise 'file query' unless check.call(Process.pid, 'file-read-data', 1, p, '/etc/hosts') == 1
  denied { File.read('/etc/hosts') }
  denied { File.open('/dev/null', 'w') {} }
  denied { UDPSocket.open { |s| s.connect('127.0.0.1', 9) } }
  denied { TCPServer.open('127.0.0.1', 0) {} }
  denied { Process.spawn('/bin/echo', 'unexpected') }
  pid = fork do
    denied { File.read('/etc/hosts') }
    raise 'parent query' unless check.call(Process.ppid, 'mach-lookup', 2, p, 'org.example.denied') == 1
  end
  raise 'fork inheritance' unless Process.wait2(pid).last.success?
RUBY

File.read('/etc/hosts')
File.open('/dev/null', 'w') {}
TCPServer.open('127.0.0.1', 0) {}
system('/usr/bin/sandbox-exec', '-p', profile, RbConfig.ruby, '-e', child, exception: true)
puts 'Seatbelt checks passed'
