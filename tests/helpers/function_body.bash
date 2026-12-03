#!/usr/bin/env bash
# ------------------------------------------------------------------------------
# OraDBA - Oracle Database Administration Toolset
# ------------------------------------------------------------------------------
# Name.......: function_body.bash
# Author.....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
# Editor.....: Stefan Oehrli
# Date.......: 2026.12.03
# Revision...: 1.2.3
# Purpose....: BATS helpers that extract a whole shell function or if-block
# Notes......: Load from a test file with 'load helpers/function_body'.
#              Replaces fixed 'grep -A <N>' line windows, which silently pass
#              or fail when the inspected code grows or shrinks.
# ------------------------------------------------------------------------------

# ------------------------------------------------------------------------------
# Function: function_body
# Purpose.: Print a complete function definition from a shell source file
# Args....: $1 - Source file
#           $2 - Function name
# Returns.: 0 if the function was found, 1 otherwise (prints nothing)
# Output..: From the line '[function ]name() {' (brace on the same or the next
#           line) up to the first following line that is exactly '}'
# ------------------------------------------------------------------------------
function_body() {
    local file="$1"
    local name="$2"
    [[ -f "${file}" && -n "${name}" ]] || return 1
    awk -v name="${name}" '
        BEGIN { re = "^(function[ \t]+)?" name "[ \t]*\\(\\)[ \t]*(\\{[ \t]*)?$" }
        !found && $0 ~ re { found = 1 }
        found { body = body $0 "\n" }
        found && $0 == "}" { printf "%s", body; done = 1; exit }
        END { exit(done ? 0 : 1) }
    ' "${file}"
}

# ------------------------------------------------------------------------------
# Function: if_block
# Purpose.: Print a complete if-block from a shell source or config file
# Args....: $1 - Source file
#           $2 - Extended regex matching the opening 'if' line
# Returns.: 0 if the block was found, 1 otherwise (prints nothing)
# Output..: From the first 'if' line matching the regex up to the 'fi' with the
#           same indentation (relies on shfmt-formatted sources)
# ------------------------------------------------------------------------------
if_block() {
    local file="$1"
    local pattern="$2"
    [[ -f "${file}" && -n "${pattern}" ]] || return 1
    awk -v pat="${pattern}" '
        !found && $0 ~ /^[ \t]*if[ \t]/ && $0 ~ pat {
            found = 1
            match($0, /^[ \t]*/)
            indent = substr($0, 1, RLENGTH)
        }
        found { body = body $0 "\n" }
        found && $0 ~ ("^" indent "fi([ \t;#]|$)") { printf "%s", body; done = 1; exit }
        END { exit(done ? 0 : 1) }
    ' "${file}"
}
