# frozen_string_literal: true

module LibAV
  class Error < StandardError; end

  class NativeError < Error
    attr_reader :code, :operation

    def initialize(code, operation = nil)
      @code = Integer(code)
      @operation = operation

      prefix = operation ? "#{operation}: " : ""
      super("#{prefix}#{Native.error_string(@code)} (#{@code})")
    end
  end

  class ClosedError < Error; end
  class EncodingError < Error; end
end
