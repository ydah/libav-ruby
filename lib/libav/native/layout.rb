# frozen_string_literal: true

module LibAV
  module Native
    module Layout
      module_function

      def for_codec_major(major)
        require_relative "v#{major}/layout"
        const_get(:"V#{major}")
      end

      def read_int(pointer, type, field)
        pointer.get_int32(offset(type, field))
      end

      def write_int(pointer, type, field, value)
        pointer.put_int32(offset(type, field), Integer(value))
      end

      def read_int64(pointer, type, field)
        pointer.get_int64(offset(type, field))
      end

      def write_int64(pointer, type, field, value)
        pointer.put_int64(offset(type, field), Integer(value))
      end

      def read_pointer(pointer, type, field)
        pointer.get_pointer(offset(type, field))
      end

      def write_pointer(pointer, type, field, value)
        pointer.put_pointer(offset(type, field), value)
      end

      def read_rational(pointer, type, field)
        position = offset(type, field)
        numerator = pointer.get_int32(position)
        denominator = pointer.get_int32(position + 4)
        Rational(numerator, denominator.zero? ? 1 : denominator)
      end

      def write_rational(pointer, type, field, value)
        rational = value.to_r
        position = offset(type, field)
        pointer.put_int32(position, rational.numerator)
        pointer.put_int32(position + 4, rational.denominator)
      end

      def field_pointer(pointer, type, field)
        pointer + offset(type, field)
      end

      def offset(type, field)
        Native.layout.fetch(type).fetch(field)
      end
    end
  end
end
