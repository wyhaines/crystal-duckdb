require "../spec_helper"
require "../support/lifecycle"

native_lifetime do
  private def bit_handles
    {NativeLifetime.values, NativeLifetime.logical_types, NativeLifetime.appenders,
     NativeLifetime.results, NativeLifetime.statements, NativeLifetime.chunks}
  end
end

# Without the statement cache, no statement outlives its query.
private def with_bits(&)
  DB.connect("duckdb::memory:?prepared_statements_cache=false") { |cnn| yield cnn.as(DuckDB::Connection) }
end

private def bits(text : String) : BitArray
  BitArray.new(text.size) { |index| text[index] == '1' }
end

describe "DuckDB BIT as BitArray" do
  it "reads, binds and appends every length around byte and inline boundaries exactly" do
    random = Random.new(7)
    with_bits do |cnn|
      before = native_lifetime { bit_handles }
      cnn.exec "CREATE TABLE bit_values (n INTEGER, text VARCHAR, v BIT)"
      texts = [*1..70, 87, 88, 89, 95, 96, 97, 1000, 4099].flat_map do |size|
        ["0" * size, "1" * size, String.build(size) { |io| size.times { io << random.rand(2) } }]
      end
      cnn.appender("bit_values") { |a| texts.each_with_index { |text, n| a.row { |r| r << n << text << bits(text) } } }
      found = 0
      cnn.query("SELECT text, v, v, v = text::BIT, v::VARCHAR, bit_length(v) FROM bit_values ORDER BY n") do |rs|
        rs.each do
          text = rs.read(String)
          value = rs.read(BitArray)
          value.should eq(bits(text))
          # Unused bits stay zero, or equal arrays would have different hashes.
          value.hash.should eq(bits(text).hash)
          rs.read.should eq(text)
          rs.read(Bool).should be_true
          rs.read(String).should eq(text)
          rs.read(Int64).should eq(text.size)
          found += 1
        end
      end
      found.should eq(texts.size)
      texts.each do |text|
        cnn.scalar("SELECT ?::VARCHAR", bits(text)).should eq(text)
        # The padding DuckDB expects, or equal values would be distinct in a GROUP BY.
        cnn.scalar("SELECT count(DISTINCT v) FROM (SELECT ? AS v UNION ALL SELECT ?::BIT)", bits(text), text).should eq(1)
      end
      native_lifetime { bit_handles.should eq(before) }
    end
  end

  it "reads NULL, keeps the untyped read and refuses other types" do
    with_bits do |cnn|
      cnn.query("SELECT '101'::BIT, NULL::BIT, '101'::BIT, '101', NULL::BIT") do |rs|
        rs.move_next.should be_true
        rs.read(BitArray?).should eq(bits("101"))
        rs.read(BitArray?).should be_nil
        rs.read(String).should eq("101")
        expect_raises(DB::ColumnTypeMismatchError) { rs.read(BitArray) }
        expect_raises(DB::ColumnTypeMismatchError) { rs.read(BitArray) }
      end
    end
  end

  it "converts nested values in both directions" do
    with_bits do |cnn|
      before = native_lifetime { bit_handles }
      list = [bits("101"), nil, bits("0" * 100)]
      cnn.exec "CREATE TABLE nested_bits (l BIT[], s STRUCT(flags BIT), m MAP(BIT, INTEGER))"
      cnn.exec "INSERT INTO nested_bits VALUES (?, ?, ?)", list, {flags: bits("01")}, {bits("11") => 1}
      cnn.appender("nested_bits") { |a| a.row { |r| r << list << {flags: bits("01")} << {bits("11") => 1} } }
      rows = 0
      cnn.query("SELECT * FROM nested_bits") do |rs|
        rs.each do
          rs.read(Array(BitArray?)).should eq(list)
          rs.read(Hash(String, BitArray)).should eq({"flags" => bits("01")})
          rs.read(Hash(BitArray, Int32)).should eq({bits("11") => 1})
          rows += 1
        end
      end
      rows.should eq(2)
      # Without a destination, the element type decides, also for an empty list.
      cnn.scalar("SELECT typeof(?)", [bits("1")]).should eq("BIT[]")
      cnn.scalar("SELECT typeof(?)", [] of BitArray).should eq("BIT[]")
      native_lifetime { bit_handles.should eq(before) }
    end
  end

  it "reads the BIT member of a UNION, and refuses another member" do
    with_bits do |cnn|
      sql = "SELECT v FROM (VALUES (1, union_value(flags := '110'::BIT)), (2, NULL)) t(i, v) ORDER BY i"
      cnn.query_all(sql, as: BitArray?).should eq([bits("110"), nil])
      cnn.query_one("SELECT [union_value(flags := '110'::BIT)]", as: Array(BitArray)).should eq([bits("110")])
      expect_raises(DB::ColumnTypeMismatchError) { cnn.query_one("SELECT union_value(n := 5)", as: BitArray) }
    end
  end

  it "refuses an empty BitArray, which DuckDB has no BIT for" do
    with_bits do |cnn|
      before = native_lifetime { bit_handles }
      cnn.exec "CREATE TABLE no_bits (v BIT)"
      expect_raises(DuckDB::Exception, /at least one bit/) { cnn.exec("INSERT INTO no_bits VALUES (?)", BitArray.new(0)) }
      expect_raises(DuckDB::Exception, /at least one bit/) { cnn.appender("no_bits") { |a| a.row { |r| r << BitArray.new(0) } } }
      cnn.scalar("SELECT count(*) FROM no_bits").should eq(0)
      native_lifetime { bit_handles.should eq(before) }
    end
  end

  it "reads through chunk vectors, checking NULL, type and bounds" do
    with_bits do |cnn|
      cnn.each_chunk("SELECT CASE WHEN i = 0 THEN '1001'::BIT END, i FROM range(2) t(i)") do |chunk|
        chunk[0].bit_array(0).should eq(bits("1001"))
        expect_raises(DuckDB::Exception, /NULL/) { chunk[0].bit_array(1) }
        expect_raises(DuckDB::Exception, /outside/) { chunk[0].bit_array(2) }
        expect_raises(DuckDB::Exception, /Cannot read bit_array from BIGINT/) { chunk[1].bit_array(0) }
      end
    end
  end

  it "logs a parameter as its bits" do
    DB::MetadataValueConverter.arg_to_log([bits("101")]).to_s.should eq(%(["BitArray[101]"]))
  end
end
