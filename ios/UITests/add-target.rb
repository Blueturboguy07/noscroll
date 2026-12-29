# Adds the UI test target and its scheme to the project, on the CI runner only:
# the committed project (and so the App Store build) does not change.
require "xcodeproj"

path = File.expand_path("../NoScroll.xcodeproj", __dir__)
project = Xcodeproj::Project.open(path)
app = project.targets.find { |t| t.name == "NoScroll" }
tests = project.new_target(:ui_test_bundle, "NoScrollUITests", :ios, "17.0")
tests.add_dependency(app)
["ScreensUITests", "WebPageUITests", "WhitePageUITests"].each do |name|
  tests.source_build_phase.add_file_reference(project.main_group.new_file("UITests/#{name}.swift"))
end
tests.build_configurations.each do |c|
  c.build_settings.merge!(
    "PRODUCT_NAME" => "NoScrollUITests",
    "PRODUCT_BUNDLE_IDENTIFIER" => "app.noscroll.uitests",
    "TEST_TARGET_NAME" => "NoScroll",
    "GENERATE_INFOPLIST_FILE" => "YES",
    "TARGETED_DEVICE_FAMILY" => "1,2",
    "SWIFT_VERSION" => "5.0",
    "CODE_SIGNING_ALLOWED" => "NO"
  )
end
project.save

scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(app)
scheme.add_test_target(tests)
scheme.save_as(path, "NoScrollUITests", true)
