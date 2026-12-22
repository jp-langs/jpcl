# completions/jpcl.bash
# Copyright (c) 2026 Clove Twilight
# SPDX-License-Identifier: MIT

_jpcl_complete() {
    local current=${COMP_WORDS[COMP_CWORD]}
    local previous=${COMP_WORDS[COMP_CWORD-1]}
    local candidates='--help -h'
    COMPREPLY=()
    if (( COMP_CWORD == 1 )); then
        candidates+=' --version validate check fmt format get has keys type set to-ini from-ini to-json from-json'
        if [[ ${COMP_WORDS[0]##*/} == jpcli || ${JPCL_EXTENDED:-} == 1 ]]; then
            candidates+=' to-yaml from-yaml to-toml from-toml'
        fi
    elif [[ $current == -* && $previous != -o && $previous != --output ]]; then
        local argument
        for argument in "${COMP_WORDS[@]:2:COMP_CWORD-2}"; do
            [[ $argument == -- ]] && return 0
        done
        case ${COMP_WORDS[1]} in
            check|validate) candidates+=' -q --quiet --json' ;;
            fmt|format) candidates+=' -w --write' ;;
            type|has) candidates+=' --pointer' ;;
            keys) candidates+=' --pointer -r --recursive --json' ;;
            get) candidates+=' --pointer -r --raw' ;;
            set) candidates+=' --pointer -r --raw -w --write' ;;
            to-*|from-*) candidates+=' -o --output' ;;
        esac
    else
        return 0
    fi
    local candidate
    for candidate in $candidates; do
        if [[ $candidate == "$current"* ]]; then
            COMPREPLY+=("$candidate")
        fi
    done
}
complete -o default -F _jpcl_complete jpcl jpcli
