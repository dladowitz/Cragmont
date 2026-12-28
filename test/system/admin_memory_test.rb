require "application_system_test_case"

class AdminMemoryTest < ApplicationSystemTestCase
  setup do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as users(:alex)
    visit admin_trips_path
    find(".admin-nav summary", text: "Backend").click
    click_link "Memory / Storage"
    assert_selector ".memory [role=status]", text: "Monitoring disabled."
    page.execute_script <<~JS
      window.monitor = window.Stimulus.getControllerForElementAndIdentifier(document.querySelector(".memory"), "memory")
    JS
  end

  teardown do
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "browser check measures navigation locally and clears on stop" do
    click_button "Start browser check"
    assert_text "Recording this tab"
    find(".admin-nav summary", text: "Trips").click
    click_link "Trips", exact: true
    assert_current_path admin_trips_path
    visit root_path
    click_link "View trips"
    assert_current_path trips_path
    assert_selector "body[data-timing-page='trips#index']"
    visit admin_memory_path
    within "[data-browser-timings-target=visits]" do
      assert_text "home#index"
      assert_text "Full load"
      assert_text "admin/trips#index"
      assert_text "Turbo"
    end
    click_button "Stop and clear"
    assert_text "Browser check off"
    assert_no_selector "[data-browser-timings-target=visits] li"
  end

  test "memory, swap and latency share a timeline and distinguish missing data from zero" do
    page.execute_script <<~JS
      const now = Date.now()
      const data = {method: "pss_swap", threaded_queue: true, groups: {web: {kib: 500000, count: 1}},
        ram_bytes: 480 * 1048576, swap_bytes: 24 * 1048576, dyno_bytes: 504 * 1048576,
        quota_bytes: 512 * 1048576}
      window.monitor.loadLive({active: true, as_of: now, readings: [
        [now - 60000, data],
        [now - 30000, {...data, interval: {requests: 0, swap_bytes: 0}}],
        [now, {...data, interval: {requests: 27, process_swap_bytes: -1048576,
          pages: [{page: "admin/reimbursements#index", count: 2, ms: 987, db_ms: 11, queries: 7}], pswpin: 412, pswpout: 0,
          response: {median: 121, p95: 825}, database: {median: 11, p95: 92}}}]
      ]})
    JS
    assert_equal [ "480.0 MB", "24.0 MB", "-1.0 MB", "412 / 0", "27", "121 ms", "825 ms", "11 ms", "92 ms" ],
      all("[data-memory-target=metric]").map(&:text)
    assert_text "Solid Queue is running in threads"
    assert_selector "[data-memory-target=pages] li", text: "admin/reimbursements#index"
    assert_selector "[data-memory-target=pages] li", text: "7 uncached queries"
    assert_selector "[data-memory-target=pages] li", text: /\d{1,2}:\d{2}:\d{2}\s+[AP]M P[SD]T/
    assert_selector ".memory-track[data-key=swap] .memory-bars span", count: 3
    assert_selector ".memory-track[data-key=response] .memory-bars span", count: 1
    assert_selector ".memory-track[data-key=database]", text: "Peak 92 ms"
    [ 1440, 760, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      find(".memory-track[data-key=response]").evaluate_script("this.scrollIntoView({block: 'center', behavior: 'instant'})")
      save_screenshot(Rails.root.join("tmp/screenshots/timings-#{width}.png"))
      assert page.evaluate_script(<<~JS)
        Array.from(document.querySelectorAll(".memory-bars span:last-child")).every(bar =>
          bar.getBoundingClientRect().left === document.querySelector(".memory-history span:last-child").getBoundingClientRect().left)
      JS
    end
    find(".memory-readings summary").send_keys(:enter)
    assert_selector ".memory-readings li:first-child", text: "P95 response 825 ms"
    assert_selector ".memory-readings li:nth-child(2)", text: "Page requests 0"
  end

  test "development previews the full storage layout without requesting a reading" do
    visit admin_memory_path
    [ 1440, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      find("#upload-storage").evaluate_script("this.scrollIntoView({block: 'center', behavior: 'instant'})")
      within "#upload-storage" do
        assert_text "Unavailable in development"
        assert_text "5 GB"
        assert_text "Staging and production share one Bucketeer bucket."
        assert_selector ".memory-stats strong", text: "—", count: 3
        assert_button "Refresh usage", disabled: true
      end
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      assert_not page.evaluate_script("performance.getEntriesByType('resource').some(entry => entry.name.includes('/memory/upload_storage'))")
      save_screenshot(Rails.root.join("tmp/screenshots/bucketeer-local-#{width}.png"))
    end
  end

  test "shared bucket snapshots refresh independently and fit desktop and mobile" do
    shared = BucketeerStorage.method(:hosted?)
    original = BucketeerStorage.method(:measure)
    BucketeerStorage.define_singleton_method(:measure) { nil }
    BucketeerStorage.define_singleton_method(:hosted?) { true }
    visit admin_memory_path
    assert_text "Usage unavailable"
    assert_text "Staging and production share one Bucketeer bucket. The usage shown here is the combined total for both environments."
    assert_text "5 GB"
    BucketeerStorage.define_singleton_method(:measure) do
      { used: 1_250_000_000, remaining: 3_750_000_000, percent: 25, measured_at: Time.current.iso8601 }
    end
    [ 1440, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      within "#upload-storage" do
        click_button "Refresh usage"
        assert_text "Measured"
        assert_text "1.25 GB"
        assert_text "3.75 GB"
        assert_text "25.00%"
      end
      find("#upload-storage").evaluate_script("this.scrollIntoView({block: 'center', behavior: 'instant'})")
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      save_screenshot(Rails.root.join("tmp/screenshots/bucketeer-#{width}.png"))
    end
    assert_empty MemorySample.all
  ensure
    BucketeerStorage.define_singleton_method(:hosted?, shared) if shared
    BucketeerStorage.define_singleton_method(:measure, original) if original
  end

  test "monitoring starts off and history survives navigation, disabling and reloading" do
    assert_empty MemorySample.all
    assert_selector "select#hours option:checked", text: /Ongoing/, visible: :all
    click_button "Enable monitoring"
    assert_text "Monitoring enabled · ongoing."
    assert_selector ".memory-history span", count: 1
    assert_selector "[data-group=web] td", text: "MB"
    previous = find("[data-memory-target=total]").text
    find(".admin-nav summary", text: "Trips").click
    click_link "Trips", exact: true
    assert_current_path admin_trips_path
    visit admin_memory_path
    assert_text "Monitoring enabled · ongoing."
    assert_selector "[data-memory-target=total]", exact_text: previous
    click_button "Disable monitoring"
    assert_text "Monitoring disabled. Last sample"
    page.refresh
    assert_button "Enable monitoring"
    assert_selector "[data-memory-target=total]", exact_text: previous
    assert_equal 1, MemorySample.count
  end

  test "hidden tabs pause only browser requests and restore persisted readings on return" do
    click_button "Enable monitoring"
    assert_text "Monitoring enabled"
    page.execute_script <<~JS
      window.monitor = window.Stimulus.getControllerForElementAndIdentifier(document.querySelector(".memory"), "memory")
      window.setVisibility = hidden => {
        Object.defineProperty(document, "hidden", { configurable: true, value: hidden })
        document.dispatchEvent(new Event("visibilitychange"))
      }
      window.setVisibility(true)
    JS
    assert page.evaluate_script("window.monitor.timer === null")
    assert MemoryRecording.active.exists?
    assert_selector ".memory-history span", count: 1
    recording = MemoryRecording.active.sole
    recording.update!(started_at: 35.seconds.ago)
    recording.memory_samples.update_all(captured_at: recording.started_at)
    MemoryRecording.capture
    page.execute_script("window.setVisibility(false); window.setVisibility(false)")
    assert_selector "[data-memory-target=count]", exact_text: "2"
    assert_equal 2, MemorySample.count
    page.execute_script("window.previousTimer = window.monitor.timer; window.setVisibility(false)")
    assert page.evaluate_script("window.previousTimer === window.monitor.timer")
  end

  test "ranks the four largest medians, reports sample shares and expires old measurements" do
    page.execute_script <<~JS
      const m = window.monitor
      clearInterval(m.timer)
      const readings = []
      const now = Date.now()
      function sample(at, values) {
        const groups = {}
        for (const [name, value] of Object.entries(values)) groups[name] = {kib: value * 1024, count: 1}
        readings.push([at, {method: "pss_swap", groups}])
      }
      sample(now - 1800000, {web: 5000})
      sample(now - 30000, {web: 100, worker: 200, supervisor: 50, scheduler: 30, dispatcher: 15, other: 5})
      sample(now, {web: 300, worker: 100, supervisor: 50, scheduler: 30, dispatcher: 15, other: 5})
      m.loadLive({active: true, as_of: now, readings})
    JS
    assert_selector ".memory-history span", count: 2
    assert_selector ".memory-ranking li", count: 4
    assert_selector ".memory-ranking li:first-child", text: "Web"
    assert_selector ".memory-ranking li:nth-child(2)", text: "Background workers"
    assert_selector "[data-memory-target=typical]", text: "450.0 MB"
    assert_equal [ "1", "300.0 MB", "60.0%", "200.0 MB", "42.5%" ], all("[data-group=web] td").map(&:text)
    [ 1440, 760, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "overflow at #{width}"
      assert_selector ".memory-table[aria-label='Memory by process group'] tbody tr", count: 6
      save_screenshot(Rails.root.join("tmp/screenshots/memory-#{width}.png"))
    end
  end

  test "live and saved readings retain their own dyno allowance, overages and process shares" do
    assert_text "100% is the dyno’s RAM allowance"
    assert_text "Sustained or severe overuse can lead to a restart."
    page.execute_script <<~JS
      const m = window.monitor
      clearInterval(m.timer)
      const now = Date.now()
      window.samples = [256, 512, 768].map((used, i) => [now - (2-i)*30000, {
        method: "pss_swap", quota_bytes: 512*1048576, dyno_bytes: used*1048576,
        groups: {web: {count: 1, kib: 102400}}
      }])
      window.showSamples = n => m.loadLive({active: true, as_of: now, readings: window.samples.slice(0,n)})
      window.showSamples(1)
    JS
    assert_text "50.0% · 256.0 MB below limit"
    page.execute_script("window.showSamples(2)")
    assert_text "100.0% · At limit"
    page.execute_script("window.showSamples(3)")
    assert_text "150.0% · 256.0 MB over limit"
    assert_selector "[data-group=web] td", text: "100.0%"
    assert_selector ".memory-history span.at-limit", count: 2
    assert_text "Dashed line = 100% of RAM (512.0 MB)"
    [ 1440, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      find(".memory-allowance").evaluate_script("this.scrollIntoView({block: 'center', behavior: 'instant'})")
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      assert page.evaluate_script("document.querySelector('.memory-limit').getBoundingClientRect().width > 180")
      save_screenshot(Rails.root.join("tmp/screenshots/quota-#{width}.png"))
    end
    start = 2.hours.ago
    recording = MemoryRecording.create!(started_at: start, ends_at: start + 1.hour)
    [ {}, { quota_bytes: 256.megabytes }, { quota_bytes: 512.megabytes, dyno_bytes: 768.megabytes } ].each_with_index do |fields, slot|
      recording.memory_samples.create!(slot: slot, captured_at: start + slot.minutes,
        reading: fields.merge(method: "pss", groups: { web: { kib: 131072, count: 1 } }))
    end
    visit admin_memory_recording_path(recording)
    assert_text "150.0% · 256.0 MB over limit"
    find("#reading-time option[value='1']", visible: :all).select_option
    assert_text "Process estimate · 128.0 MB of 256.0 MB · 50.0%"
    assert_text "Swap is unavailable"
    find("#reading-time option[value='0']", visible: :all).select_option
    assert_text "RAM allowance unavailable for this reading."
  end

  test "sparse and full histories label the latest bar without overlap and expose every value" do
    page.execute_script("clearInterval(window.monitor.timer)")
    [ 1, 3, 60 ].each do |count|
      page.execute_script <<~JS
        const m = window.monitor
        const now = Date.now()
        m.samples = Array.from({ length: #{count} }, (_, i) => ({ time: now - (#{count} - i - 1) * 30000, total: (500 + i) * 1024 }))
        m.drawHistory(now)
      JS
      [ 1440, 760, 360 ].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
        page.evaluate_async_script("const done = arguments[0]; requestAnimationFrame(() => requestAnimationFrame(() => done(true)))")
        assert_selector ".memory-history span:last-child b", exact_text: "#{499 + count}.0 MB"
        labels = all(".memory-history b", visible: true)
        assert_operator labels.size, :>=, 2 if count == 60
        labels.each_cons(2) { |a, b| assert_operator a.native.rect.x + a.native.rect.width, :<, b.native.rect.x }
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
        save_screenshot(Rails.root.join("tmp/screenshots/memory-full-#{width}.png")) if count == 60
      end
    end
    find(".memory-readings summary").click
    assert_selector ".memory-readings li", count: 60
    assert_selector ".memory-readings li:first-child", text: "559.0 MB"
    assert_selector ".memory-readings li:last-child", text: "500.0 MB"
  end

  test "timed monitoring can stop early, retain readings and delete with confirmation" do
    assert_select "Duration", options: [ "Ongoing", "1 hour", "4 hours", "8 hours", "12 hours" ]
    select "4 hours", from: "Duration"
    click_button "Enable monitoring"
    assert_text "Recording · 4 hours"
    assert_text "Monitoring enabled · 4-hour recording"
    assert_no_button "Enable monitoring"
    click_button "Disable monitoring"
    assert_text "Stopped early"
    assert_text "Monitoring disabled. Last sample"
    click_link "View recording"
    assert_text "1 saved"
    assert_selector "[data-memory-target=total]", text: "MB"
    assert_selector "[data-group=web] td", text: "MB"
    assert_no_button "Enable monitoring"
    click_button "Delete recording"
    within("dialog[open]") { click_button "Cancel" }
    assert_button "Delete recording"
    click_button "Delete recording"
    within("dialog[open]") { click_button "Delete recording" }
    assert_text "Recording and its samples deleted."
    assert_button "Enable monitoring"
    assert_empty MemorySample.all
    assert_empty MemoryRecording.all
  end

  test "storage controls and a 12-hour recording work at desktop and mobile widths" do
    fill_in "Verified plan limit", with: "5"
    select "GB", from: "Unit"
    click_button "Save limit"
    assert_text "5,000,000,000 bytes"
    assert_text "5 GB"
    click_button "Reset to 1 GB"
    assert_text "Reference limit restored to 1 GB"
    start = 13.hours.ago.change(usec: 0)
    recording = MemoryRecording.create!(started_at: start, ends_at: start + 12.hours)
    MemorySample.insert_all!((0...1440).map do |i|
      { memory_recording_id: recording.id, slot: i, captured_at: start + i * 30,
        reading: { method: "pss_swap", groups: { web: { kib: 1024 * (100 + i), count: 1 }, worker: { kib: 102400, count: 1 } } } }
    end)
    [ 1440, 760, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      visit admin_memory_path
      page.refresh
      find("#storage").evaluate_script("this.scrollIntoView()")
      assert_text "Saved · 12 hours"
      assert_selector ".recording-storage strong", text: /[0-9.]+ KB/
      find(".recording-storage").evaluate_script("this.scrollIntoView({block: 'center', behavior: 'instant'})")
      save_screenshot(Rails.root.join("tmp/screenshots/recording-storage-#{width}.png"))
      find("#storage").evaluate_script("this.scrollIntoView()")
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "Storage overflow at #{width}"
      assert_selector "#largest-tables tbody tr", count: 10
      find("#largest-tables").evaluate_script("this.scrollIntoView({block: 'start', behavior: 'instant'})")
      assert page.evaluate_script("document.querySelector('#largest-tables').scrollWidth <= document.querySelector('#largest-tables').clientWidth")
      save_screenshot(Rails.root.join("tmp/screenshots/storage-#{width}.png"))
      click_link "View recording"
      assert_text "1440 saved · 0 missing"
      assert_selector ".memory-history span", count: 60
      assert_selector "[data-memory-target=typical]", text: "919.5 MB"
      assert_selector "[data-memory-target=total]", text: "1639.0 MB"
      find("#reading-time option[value='0']", visible: :all).select_option
      assert_selector "[data-memory-target=total]", text: "200.0 MB"
      assert_selector "[data-group=web] td", text: "50.0%"
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "Recording overflow at #{width}"
      save_screenshot(Rails.root.join("tmp/screenshots/recording-#{width}.png"))
    end
    click_button "Delete recording"
    within("dialog[open]") { click_button "Delete recording" }
    assert_text "Recording and its samples deleted."
    assert_empty MemorySample.where(memory_recording_id: recording.id)
  end

  test "failed refresh keeps previous readings and access loss clears them" do
    click_button "Enable monitoring"
    assert_text "Monitoring enabled"
    page.execute_script <<~JS
      window.monitor = window.Stimulus.getControllerForElementAndIdentifier(document.querySelector(".memory"), "memory")
      window.originalFetch = window.fetch
      window.fetch = async () => new Response(null, {status: 503})
      window.monitor.poll()
    JS
    assert_text "Sample unavailable."
    assert_selector "[data-memory-target=total]", text: "MB"
    assert_selector "[data-memory-target=typical]", text: "MB"
    page.execute_script("window.fetch = window.originalFetch; window.monitor.poll()")
    assert_selector ".memory [role=status]", text: "Monitoring enabled"
    page.execute_script("window.fetch = async () => new Response(null, {status: 403}); window.monitor.poll()")
    assert_text "Access ended."
    assert_no_selector ".memory-ranking li"
    assert_selector "[data-memory-target=count]", exact_text: "0"
  ensure
    page.execute_script("if (window.originalFetch) window.fetch = window.originalFetch")
  end
end
