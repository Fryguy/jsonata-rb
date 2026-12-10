# frozen_string_literal: true

# (c) Copyright IBM Corp. 2016, 2018 All Rights Reserved
#   Project name: JSONata
#   This project is licensed under the MIT License, see LICENSE

# Port of jsonata-js src/signature.js

module Jsonata
  class Signature
    # A mapping between the function signature symbols and the full plural of the type
    # Expected to be used in error messages
    ARRAY_SIGNATURE_MAPPING = {
      'a' => 'arrays',
      'b' => 'booleans',
      'f' => 'functions',
      'n' => 'numbers',
      'o' => 'objects',
      's' => 'strings'
    }.freeze

    Param = Struct.new(:regex, :type, :array, :context, :context_regex, :subtype)

    # (jsonata-js: the object literal returned by toAtom)
    Atom = Struct.new(:mask, :min, :max, :lazy) # rubocop:disable Lint/StructNewOverride

    attr_reader :definition

    # Parses a function signature definition and returns a validation function
    # @param signature [String] the signature between the <angle brackets>
    def initialize(signature)
      @definition = signature
      # create a Regex that represents this signature and return a function that when invoked,
      # returns the validated (possibly fixed-up) arguments, or throws a validation error
      # step through the signature, one symbol at a time
      position = 1
      @params = []
      param = Param.new
      prev_param = param
      next_param = lambda do
        @params.push(param)
        prev_param = param
        param = Param.new
      end

      while position < signature.length
        symbol = signature[position]
        if symbol == ':'
          # TODO figure out what to do with the return type
          # ignore it for now
          break
        end

        case symbol
        when 's', 'n', 'b', 'l', 'o' # string, number, boolean, null, object
          param.regex = "[#{symbol}m]"
          param.type = symbol
          next_param.call
        when 'a' # array
          #  normally treat any value as singleton array
          param.regex = '[asnblfom]'
          param.type = symbol
          param.array = true
          next_param.call
        when 'f' # function
          param.regex = 'f'
          param.type = symbol
          next_param.call
        when 'j' # any JSON type
          param.regex = '[asnblom]'
          param.type = symbol
          next_param.call
        when 'x' # any type
          param.regex = '[asnblfom]'
          param.type = symbol
          next_param.call
        when '-' # use context if param not supplied
          prev_param.context = true
          prev_param.context_regex = Regexp.new(prev_param.regex) # pre-compiled to test the context type at runtime
          prev_param.regex += '?'
        when '?', '+' # optional param, one or more
          prev_param.regex += symbol
        when '(' # choice of types
          # search forward for matching ')'
          end_paren = find_closing_bracket(signature, position, '(', ')')
          choice = signature[(position + 1)...end_paren]
          if choice.index('<').nil?
            # no parameterized types, simple regex
            param.regex = "[#{choice}m]"
          else
            # TODO harder
            raise Jsonata::Error.new('S0402', :value => choice, :offset => position)
          end
          param.type = "(#{choice})"
          position = end_paren
          next_param.call
        when '<' # type parameter - can only be applied to 'a' and 'f'
          if prev_param.type == 'a' || prev_param.type == 'f'
            # search forward for matching '>'
            end_pos = find_closing_bracket(signature, position, '<', '>')
            prev_param.subtype = signature[(position + 1)...end_pos]
            position = end_pos
          else
            raise Jsonata::Error.new('S0401', :value => prev_param.type, :offset => position)
          end
        end
        position += 1
      end
      regex_str = "^#{@params.map { |p| "(#{p.regex})" }.join}$"
      Regexp.new(regex_str)
      @atoms = @params.map { |p| to_atom(p) }
    end

    def validate(args, context)
      supplied_sig = args.map { |arg| get_symbol(arg) }.join
      is_valid = match_atoms(@atoms, supplied_sig, true)
      throw_validation_error(args, supplied_sig) unless is_valid

      validated_args = []
      arg_index = 0
      @params.each_with_index do |param, index|
        arg = args[arg_index]
        match = is_valid[index]
        if match == ''
          if param.context && param.context_regex
            # substitute context value for missing arg
            # first check that the context value is the right type
            context_type = get_symbol(context)
            # test contextType against the regex for this arg (without the trailing ?)
            if param.context_regex.match?(context_type)
              validated_args.push(context)
            else
              # context value not compatible with this argument
              raise Jsonata::Error.new('T0411', :value => context, :index => arg_index + 1)
            end
          else
            validated_args.push(arg)
            arg_index += 1
          end
        else
          # may have matched multiple args (if the regex ends with a '+')
          # split into single tokens
          match.each_char do |single|
            arg = args[arg_index]
            if param.type == 'a'
              if single == 'm'
                # missing (undefined)
                arg = nil
              else
                array_ok = true
                # is there type information on the contents of the array?
                unless param.subtype.nil?
                  if single != 'a' && match != param.subtype
                    array_ok = false
                  elsif single == 'a'
                    if arg.length.positive?
                      item_type = get_symbol(arg[0])
                      if item_type != param.subtype[0] # TODO recurse further
                        array_ok = false
                      else
                        # make sure every item in the array is this type
                        array_ok = arg.all? { |val| get_symbol(val) == item_type }
                      end
                    end
                  end
                end
                unless array_ok
                  raise Jsonata::Error.new('T0412', :value => arg, :index => arg_index + 1,
                                                    :type => ARRAY_SIGNATURE_MAPPING[param.subtype])
                end
                # the function expects an array. If it's not one, make it so
                arg = [arg] if single != 'a'
              end
            end
            validated_args.push(arg)
            arg_index += 1
          end
        end
      end
      validated_args
    end

    private

    # returns the position of the closing symbol (e.g. bracket) in a string
    # that balances the opening symbol at position start
    def find_closing_bracket(str, start, open_symbol, close_symbol)
      depth = 1
      position = start
      while position < str.length
        position += 1
        symbol = str[position]
        if symbol == close_symbol
          depth -= 1
          break if depth.zero? # we're done
        elsif symbol == open_symbol
          depth += 1
        end
      end
      position
    end

    def get_symbol(value)
      if Utils.function?(value)
        'f'
      else
        case value
        when String then 's'
        when Numeric then 'n'
        when true, false then 'b'
        when NULL then 'l'
        when Array then 'a'
        when nil then 'm' # any value can be undefined, but should be allowed to match - m for missing
        else 'o'
        end
      end
    end

    def throw_validation_error(bad_args, bad_sig)
      # the error is at the first argument that the parameters before it can't take
      low = 0
      high = @atoms.length
      while low < high
        middle = (low + high) / 2
        if match_atoms(@atoms[0, middle + 1], bad_sig, false).nil?
          high = middle
        else
          low = middle + 1
        end
      end
      good_to = low.zero? ? 0 : match_atoms(@atoms[0, low], bad_sig, false).join.length
      raise Jsonata::Error.new('T0410', :value => bad_args[good_to], :index => good_to + 1)
    end

    # Describes the regular expression of a parameter as an atom: a bitmask of the symbols that it accepts, how many it
    # takes, and whether it takes as few as it can (lazy) rather than as many
    # @param param [Param] the parameter
    # @return [Atom] the atom
    def to_atom(param)
      bracketed = param.regex[0] == '['
      end_pos = bracketed ? param.regex.index(']') + 1 : 1
      quantifier = param.regex[end_pos..]
      symbols = bracketed ? param.regex[1...(end_pos - 1)] : param.regex[0]
      mask = 0
      symbols.length.times do |i|
        mask |= symbol_bit(symbols, i)
      end
      Atom.new(
        mask,
        quantifier[0] == '?' ? 0 : 1,
        quantifier[0] == '+' ? Float::INFINITY : 1,
        quantifier[1] == '?'
      )
    end

    # Matches the symbols of the arguments to atoms as the regular expression of the atoms would, but without
    # backtracking: each atom takes the longest run of symbols (or the shortest, if it is lazy) that leaves a match for
    # the atoms after it
    # @param atoms [Array] the atoms
    # @param symbols [String] the symbols of the arguments
    # @param to_end [Boolean] true if the atoms must match all of the symbols
    # @return [Array, nil] the symbols that each atom matched, or null if the atoms don't match
    def match_atoms(atoms, symbols, to_end)
      matched = take_runs(atoms, symbols, to_end)
      if matched.nil?
        fits = fit_table(atoms, symbols, to_end)
        if fits[0][0] == 1
          matched = take_runs(atoms, symbols, to_end, fits)
        end
      end
      matched
    end

    # Gives each atom in turn the run of symbols that it prefers: the longest, or the shortest if it is lazy, or, given a
    # table of where the atoms fit, the longest or shortest that leaves a match for the atoms after it
    # @param atoms [Array] the atoms
    # @param symbols [String] the symbols of the arguments
    # @param to_end [Boolean] true if the atoms must match all of the symbols
    # @param fits [Array] the table that fitTable makes
    # @return [Array, nil] the symbols that each atom took, or null if they don't match
    def take_runs(atoms, symbols, to_end, fits = nil)
      matched = []
      start = 0
      atoms.each_with_index do |atom, i|
        longest = start
        longest += 1 while longest - start < atom.max && accepts(atom, symbols, longest)
        return nil if longest - start < atom.min

        end_pos = atom.lazy ? start + atom.min : longest
        # (jsonata-js: !fits[i + 1][end] - a 0 entry is truthy in Ruby)
        end_pos += atom.lazy ? 1 : -1 while fits && fits[i + 1][end_pos] != 1
        matched.push(symbols[start...end_pos])
        start = end_pos
      end
      !to_end || start == symbols.length ? matched : nil
    end

    # Makes a table of where atoms fit: for each atom, and each position in the symbols, whether that atom and the
    # atoms after it match the symbols from that position
    # @param atoms [Array] the atoms
    # @param symbols [String] the symbols of the arguments
    # @param to_end [Boolean] true if the atoms must match all of the symbols
    # @return [Array] for each atom, and one more for the end, a Uint8Array of the positions
    def fit_table(atoms, symbols, to_end)
      length = symbols.length
      fits = Array.new(atoms.length + 1)
      # (jsonata-js: new Uint8Array(length + 1))
      fits[atoms.length] = Array.new(length + 1, 0)
      (0..length).each do |p|
        fits[atoms.length][p] = !to_end || p == length ? 1 : 0
      end
      (atoms.length - 1).downto(0) do |i|
        atom = atoms[i]
        run = 0
        next_fit = length + 1
        next_fit_after = length + 1
        fits[i] = Array.new(length + 1, 0)
        length.downto(0) do |p|
          next_fit_after = next_fit
          next_fit = p if fits[i + 1][p] == 1
          run = accepts(atom, symbols, p) ? run + 1 : 0
          fits[i][p] = (atom.min.zero? ? next_fit : next_fit_after) <= p + [atom.max, run].min ? 1 : 0
        end
      end
      fits
    end

    # Tests whether an atom accepts the symbol at a position
    # @param atom [Atom] the atom
    # @param symbols [String] the symbols of the arguments
    # @param position [Integer] the position
    # @return [Boolean] true if there is a symbol at the position, and the atom accepts it
    def accepts(atom, symbols, position)
      position < symbols.length && atom.mask.anybits?(symbol_bit(symbols, position))
    end

    # Gives the bit of a symbol, a lowercase letter, in the bitmasks of atoms
    # @param symbols [String] symbols
    # @param position [Integer] the position of the symbol
    # @return [Integer] the bit
    def symbol_bit(symbols, position)
      1 << (symbols[position].ord - 97)
    end
  end
end
