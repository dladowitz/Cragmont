module Ui
  class WarningComponent < BaseComponent
    TEMPLATE = "ui/warning"
    attr_reader :heading

    def initialize(heading:, **attributes)
      super(role: "status", **attributes)
      @heading = heading
      add_classes("carabiner-warning", "warning-status")
    end
  end
end
