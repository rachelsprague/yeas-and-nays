# Tests for _plugins/yan_data.rb, split by area into yan_data_*_test.rb (shared
# setup in yan_data_helper.rb). Run with `make sitetest`; one area alone with
# `bundle exec ruby test/yan_data_<area>_test.rb`. A new page area's tests go in a
# new yan_data_<area>_test.rb (it's picked up here), so features don't all edit
# one file; a fixture other files use goes in yan_data_helper.rb.

Dir[File.join(__dir__, "yan_data_*_test.rb")].sort.each { |f| require f }
