require "bit_array"

# :nodoc:
# DuckDB stores a BIT as one byte holding the number of padding bits, then the
# padding (ones) and the bits, from the high end of each byte. BitArray stores
# bits from the low end and keeps its unused bits zero.
module DuckDB::Bits
  def self.read(bytes : UInt8*, length : Int32) : BitArray
    padding = bytes[0]
    value = BitArray.new((length - 1) * 8 - padding)
    slice = value.to_slice
    slice.size.times do |index|
      byte = bytes[index + 1] << padding
      byte |= bytes[index + 2] >> (8 - padding) if index + 1 < slice.size
      slice[index] = byte.bit_reverse
    end
    value
  end

  # The bytes of duckdb_bit, which duckdb_create_bit copies.
  def self.write(value : BitArray) : Bytes
    raise ValueBuilder::ConversionError.new("A BIT needs at least one bit") if value.empty?
    padding = (-value.size % 8).to_u8
    slice = value.to_slice
    bytes = Bytes.new(slice.size + 1)
    bytes[0] = padding
    carried = ~(UInt8::MAX >> padding)
    slice.each_with_index(1) do |byte, index|
      byte = byte.bit_reverse
      bytes[index] = carried | (byte >> padding)
      carried = byte << (8 - padding)
    end
    bytes
  end
end
