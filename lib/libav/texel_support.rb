# frozen_string_literal: true

module LibAV
  module TexelSupport
    module_function

    def image(width:, height:, data:)
      load!
      Texel::Image.new(
        width:, height:, channels: 4, dtype: :u8,
        color_space: :srgb, data:
      )
    end

    def load!
      return if defined?(Texel::Image)

      require "texel"
    rescue LoadError => error
      raise LoadError,
            "Texel output requires the optional 'texel' gem (#{error.message})"
    end
  end
end
