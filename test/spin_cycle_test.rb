require "spin_cycle"

puts "version=#{SpinCycle::VERSION}"
puts "init_count=#{SpinCycle.init_count}"
puts "ascii=#{SpinCycle.label("ruby")}"
puts "trimmed=#{SpinCycle.label("  spinel  ")}"
puts "unicode=#{SpinCycle.label("ルビー ruby")}"
puts "tags=#{SpinCycle.join_tags(["ruby", "", "  ", "ルビー", nil, "native"])}"
puts "empty_tags=#{SpinCycle.join_tags([])}"

begin
  SpinCycle.label("   ")
  puts "blank_error=missed"
rescue ArgumentError => e
  puts "blank_error=#{e.message}"
end

begin
  SpinCycle.label(nil)
  puts "nil_error=missed"
rescue ArgumentError => e
  puts "nil_error=#{e.message}"
end
