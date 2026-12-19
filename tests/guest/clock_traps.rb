# SPDX-License-Identifier: GPL-3.0-or-later
# Run with portable Ruby under a standalone macOS ikernel and fresh --scratch.
require 'fiddle'
int = Fiddle::TYPE_INT
ptr = Fiddle::TYPE_VOIDP
lib = Fiddle::Handle::DEFAULT
sleep_trap = Fiddle::Function.new(lib['clock_sleep_trap'], [int, int, int, int, ptr], int)
host = Fiddle::Function.new(lib['mach_host_self'], [], int).call
clock = [0].pack('L')
get_clock = Fiddle::Function.new(lib['host_get_clock_service'], [int, int, ptr], int)
raise 'clock service' unless get_clock.call(host, 0, clock).zero?

[[0, 0, 0, 0], [clock.unpack1('L'), 1, 0, 0], [host, 0, 0, 4],
 [0, 3, 0, 18], [0, 1, -1, 18], [0, 1, 1_000_000_000, 18]].each do |name, type, ns, expected|
  wake = [0, 0].pack('LL')
  result = sleep_trap.call(name, type, 0, ns, wake)
  raise "clock_sleep_trap returned #{result}" unless result == expected
  sec, nsec = wake.unpack('LL')
  raise 'invalid wake time' if result.zero? && (sec.zero? || nsec >= 1_000_000_000)
end

# Only try invalid calendar writes here. A successful adjustment changes every guest process.
set = Fiddle::Function.new(lib['settimeofday'], [ptr, ptr], int)
raise 'negative time' unless set.call([-1, 0, 0].pack('qii'), nil) == -1 && Fiddle.last_error == Errno::EPERM::Errno
puts 'Clock traps passed'
