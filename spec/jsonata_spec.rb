# frozen_string_literal: true

# Specs for the Ruby-specific API. The behavior of the JSONata language itself is
# tested by the jsonata-js test suite (see test_suite_spec.rb).

RSpec.describe Jsonata do
  it 'has a version number' do
    expect(Jsonata::VERSION).not_to be_nil
  end

  describe '.evaluate' do
    it 'evaluates an expression against data' do
      expect(described_class.evaluate('$sum(example.value)', {:example => [{:value => 4}, {:value => 7}, {:value => 13}]}))
        .to eq(24)
    end

    it 'accepts variable bindings' do
      expect(described_class.evaluate('value > $threshold', {:value => 150}, {:threshold => 100})).to be(true)
    end
  end

  describe 'input conversion' do
    it 'accepts Symbol keys' do
      expect(described_class.evaluate('a.b', {:a => {:b => 1}})).to eq(1)
    end

    it 'treats nested nil as JSON null' do
      expect(described_class.evaluate('$type(a)', {:a => nil})).to eq('null')
    end

    it 'treats a top-level nil input as undefined' do
      expect(described_class.evaluate('$type($)', nil)).to be_nil
    end

    it 'skips Procs in the input when collecting descendants' do
      data = {:obj => {:a => {:b => 'x'}, :fn => -> { 1 }}}
      expect(described_class.evaluate('$count(obj.**)', data)).to eq(3)
      expect(described_class.evaluate('[obj.**[$type($) = "function"]]', data)).to eq([])
    end
  end

  describe 'output conversion' do
    it 'returns JSON null as nil' do
      expect(described_class.evaluate('null')).to be_nil
    end

    it 'returns plain Arrays' do
      expect(described_class.evaluate('[1..3]').class).to eq(Array)
    end

    it 'returns integral numbers as Integers' do
      expect(described_class.evaluate('3 * 2.0')).to eql(6)
    end
  end

  describe Jsonata::Expression do
    describe '#evaluate_raw' do
      it 'distinguishes JSON null from undefined' do
        expect(described_class.new('null').evaluate_raw).to be(Jsonata::NULL)
        expect(described_class.new('nothing').evaluate_raw({})).to be_nil
      end

      it 'keeps $millis() and $now() fixed within each of overlapping evaluations' do
        expr = described_class.new('($m := $millis(); $n := $now(); $pause($m); [$m = $millis(), $n = $now()])')
        second_millis = nil
        second = nil
        pause_first = lambda do |first_millis|
          # make sure the overlapping evaluation captures a later timestamp
          sleep(0.001) while Process.clock_gettime(Process::CLOCK_REALTIME, :millisecond) <= first_millis
          second = expr.evaluate(nil, :pause => ->(millis) { second_millis = millis })
          expect(second_millis).to be > first_millis
          nil
        end
        expect(expr.evaluate(nil, :pause => pause_first)).to eq([true, true])
        expect(second).to eq([true, true])
      end
    end

    describe '#assign' do
      it 'binds a value' do
        expr = described_class.new('$x + 1')
        expr.assign('x', 41)
        expect(expr.evaluate).to eq(42)
      end

      it 'binds a Ruby function' do
        expr = described_class.new('$double(value)')
        expr.assign('double', ->(x) { x * 2 })
        expect(expr.evaluate({:value => 21})).to eq(42)
      end
    end

    describe '#register_function' do
      it 'registers a function with a signature' do
        expr = described_class.new('$add(1, 2)')
        expr.register_function('add', ->(a, b) { a + b }, '<nn:n>')
        expect(expr.evaluate).to eq(3)
      end

      it 'validates arguments against the signature' do
        expr = described_class.new('$add(1, "2")')
        expr.register_function('add', ->(a, b) { a + b }, '<nn:n>')
        expect { expr.evaluate }.to raise_error(Jsonata::Error) { |e| expect(e.code).to eq('T0410') }
      end

      it 'accepts a block' do
        expr = described_class.new('$greet("World")')
        expr.register_function('greet', '<s:s>') { |name| "Hello, #{name}" }
        expect(expr.evaluate).to eq('Hello, World')
      end

      it 'lets $each and $sift skip a key that a function deletes from the input' do
        expr = described_class.new('[$each($, function($v, $k){ $k = "first" ? ($drop($); $v) : $v })]')
        expr.register_function('drop', ->(obj) { obj.delete('secret') && true }, '<o:b>')
        expect(expr.evaluate({'first' => 1, 'secret' => 'own'})).to eq([1])

        expr = described_class.new('$sift($, function($v, $k){ $k = "first" ? $drop($) : true })')
        expr.register_function('drop', ->(obj) { obj.delete('secret') && true }, '<o:b>')
        expect(expr.evaluate({'first' => 1, 'secret' => 'own'})).to eq({'first' => 1})
      end
    end

    describe '#ast' do
      it 'returns the parsed expression' do
        expect(described_class.new('a.b').ast).to include(:type => 'path')
      end
    end
  end

  describe Jsonata::Error do
    it 'is raised for syntax errors' do
      expect { Jsonata.evaluate('1 +') }.to raise_error(Jsonata::Error) { |e|
        expect(e.code).to eq('S0207')
        expect(e.position).to eq(3)
        expect(e.message).to eq('Unexpected end of expression')
      }
    end

    it 'is raised for evaluation errors' do
      expect { Jsonata.evaluate('$error("oops")') }.to raise_error(Jsonata::Error, 'oops')
    end

    it 'is raised when a transform matches a value provided by the host' do
      settings = {'limit' => 10}
      expect { Jsonata.evaluate('{} ~> | $settings | {"limit": 0} |', {}, {:settings => settings}) }
        .to raise_error(Jsonata::Error) { |e| expect(e.code).to eq('D1014') }
      expect(settings).to eq('limit' => 10)

      fn = ->(x) { x }
      expect { Jsonata.evaluate('{} ~> | $fn | {"x": 1} |', {}, {:fn => fn}) }
        .to raise_error(Jsonata::Error) { |e| expect(e.code).to eq('D1014') }
    end

    it 'is raised when a transform matches a built-in function' do
      expect { Jsonata.evaluate('{} ~> | $string | {"implementation": null} |') }
        .to raise_error(Jsonata::Error) { |e|
          expect(e.code).to eq('D1014')
          expect(e.position).to eq(7)
        }
    end

    it 'is raised when a transform matches the input through $$' do
      input = {'a' => {'b' => 1}}
      expect { Jsonata.evaluate('$ ~> | $$.a | {"x": 1} |', input) }
        .to raise_error(Jsonata::Error) { |e| expect(e.code).to eq('D1014') }
      # an expression-level $clone does not replace the built-in one used by transforms
      expect { Jsonata.evaluate('($clone := function($o) { $o }; $ ~> | [a, $$.a] | {"b": 2} |)', input) }
        .to raise_error(Jsonata::Error) { |e| expect(e.code).to eq('D1014') }
    end

    it 'is not raised when a transform with a host-provided $clone matches the input through $$' do
      input = {'a' => {'b' => 1}}
      clone = ->(o) { o }
      expect { Jsonata.evaluate('$ ~> | [a, $$.a] | {"b": 2} |', input, {:clone => clone}) }
        .not_to raise_error
    end

    it 'is raised when the host overrides $clone with a non-function' do
      expect { Jsonata.evaluate('{} ~> | $ | {"x": 1} |', {}, {:clone => 5}) }
        .to raise_error(Jsonata::Error) { |e| expect(e.code).to eq('T2013') }
      expect(Jsonata.evaluate('($clone := 5; {} ~> | $ | {"x": 1} |)', {})).to eq('x' => 1)
    end

    it 'is raised when the update of a transform is a function' do
      expect { Jsonata.evaluate('($f := function(){1}; {} ~> | $ | $f, "_jsonata_lambda" |)', {}) }
        .to raise_error(Jsonata::Error) { |e|
          expect(e.code).to eq('T2011')
          expect(e.value).to be_nil
        }
      expect { Jsonata.evaluate('{} ~> | $ | $lookup, "_jsonata_function" |', {}) }
        .to raise_error(Jsonata::Error) { |e| expect(e.code).to eq('T2011') }
      fn = ->(x) { x }
      expect { Jsonata.evaluate('{} ~> | $ | $fn |', {}, {:fn => fn}) }
        .to raise_error(Jsonata::Error) { |e| expect(e.code).to eq('T2011') }
    end

    it 'sets a __proto__ key of a transform update as an own entry' do
      expect(Jsonata.evaluate('{} ~> | $ | {"__proto__": {"injected": true}} |', {}))
        .to eq('__proto__' => {'injected' => true})
    end
  end
end
