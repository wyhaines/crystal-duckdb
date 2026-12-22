require "../spec_helper"
require "../support/lifecycle"

describe "DuckDB::Appender#append_default" do
  it "appends defaults, or NULL without one, between direct and converted values in row order" do
    with_cnn do |cnn|
      cnn.exec "CREATE TABLE guides (id INTEGER, answer INTEGER DEFAULT 42, note VARCHAR, tags VARCHAR[] DEFAULT ['a','b'])"
      # The list always takes DuckDB's own conversion, and so does a default.
      cnn.appender("guides") do |a|
        5000.times do |id|
          a.row do |r|
            r << id
            id % 3 == 0 ? r.append_default : (r << id)
            id % 5 == 0 ? r.append_default : (r << "n#{id}")
            id % 7 == 0 ? r.append_default : (r << ["c"])
          end
        end
      end
      expected = Array.new(5000) { |id| {id, id % 3 == 0 ? 42 : id, id % 5 == 0 ? nil : "n#{id}", id % 7 == 0 ? "[a, b]" : "[c]"} }
      cnn.query_all("SELECT id, answer, note, tags::VARCHAR FROM guides", as: {Int32, Int32, String?, String}).should eq(expected)
    end
  end

  it "keeps the row order when a default follows rows still waiting in the chunk" do
    random = Random.new(3)
    with_cnn do |cnn|
      # Both columns are written straight into the chunk, so only a default ever drains it early.
      cnn.exec "CREATE TABLE waiting (id INTEGER, answer INTEGER DEFAULT 42)"
      expected = [] of {Int32, Int32?}
      cnn.appender("waiting") do |a|
        until expected.size > 9000
          case random.rand(400)
          when 0
            ids = Array.new(random.rand(3000)) { |n| expected.size + n }
            a.append_columns(ids, ids)
            ids.each { |id| expected << {id, id} }
          when 1
            a.flush
          when 2, 3
            a.row { |r| (r << expected.size).append_default }
            expected << {expected.size, 42}
          else
            value = random.rand(9) == 0 ? nil : expected.size
            a.row { |r| r << expected.size << value }
            expected << {expected.size, value}
          end
        end
      end
      expected.count { |_, answer| answer == 42 }.should be > 5
      cnn.query_all("SELECT id, answer FROM waiting", as: {Int32, Int32?}).should eq(expected)
    end
  end

  it "gives every row the moment the appender opened for now()" do
    with_cnn do |cnn|
      cnn.exec "CREATE TABLE stamped (id INTEGER, opened TIMESTAMP DEFAULT now()::TIMESTAMP)"
      cnn.appender("stamped") do |a|
        a.row { |r| (r << 1).append_default }
        sleep 20.milliseconds
        a.row { |r| (r << 2).append_default }
      end
      cnn.scalar("SELECT count(DISTINCT opened) FROM stamped").should eq(1)
    end
  end

  it "chains, and refuses a row that is already full or a closed appender" do
    with_cnn do |cnn|
      cnn.exec "CREATE TABLE pairs (a INTEGER DEFAULT 1, b INTEGER DEFAULT 2)"
      appender = cnn.appender("pairs")
      (appender.append_default << 5).should be(appender)
      expect_raises(DuckDB::Exception, /No appender column at index 2/) { appender.append_default }
      appender.end_row
      appender.close
      expect_raises(DuckDB::Exception, /closed/) { appender.append_default }
      cnn.query_one("SELECT a, b FROM pairs", as: {Int32, Int32}).should eq({1, 5})
    end
  end

  it "never turns a default that DuckDB must evaluate for each row into NULL" do
    with_cnn do |cnn|
      cnn.exec "CREATE SEQUENCE ids START 7"
      cnn.exec "CREATE TABLE numbered (id INTEGER DEFAULT nextval('ids'), name VARCHAR)"
      expect_raises(DuckDB::Exception, /not a foldable default/) { cnn.appender("numbered") { |a| a.row { |r| r.append_default << "x" } } }
      cnn.scalar("SELECT count(*) FROM numbered").should eq(0)
    end
  end
end
