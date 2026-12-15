#! /bin/sh
# Shared helper sourced by run-eslint, run-pylint and run-stylelint. Not
# intended to be run directly.
#
# Rewrites the caller's positional parameters in place, prefixing ./ to each
# argument that starts with '-', so a file name starting with '-' is never
# read as the tool's option. Every other argument, the empty one included, is
# kept as it is, and the order is kept.
#
# The loop runs at the top level of this file rather than in a function,
# because a POSIX sh function cannot change its caller's positional
# parameters, while a file sourced with `.` and no arguments shares them. It
# must therefore be sourced with no arguments, from the wrapper's top level.

for _arg do
    shift
    case "$_arg" in
        -*) set -- "$@" "./$_arg" ;;
        *) set -- "$@" "$_arg" ;;
    esac
done
