# completions/jpcl.zsh
# Copyright (c) 2026 Clove Twilight
# SPDX-License-Identifier: MIT

_jpcl_complete() {
    local -a commands options
    commands=(validate check fmt format get has keys type set to-ini from-ini to-json from-json)
    if [[ ${words[1]:t} == jpcli || ${JPCL_EXTENDED:-} == 1 ]]; then
        commands+=(to-yaml from-yaml to-toml from-toml)
    fi
    if (( CURRENT == 2 )); then
        compadd -- --help -h --version "${commands[@]}"
        return
    fi
    options=('-h[Show usage]' '--help[Show usage]')
    case $words[2] in
        get|has|type|keys|set) options+=('--pointer[Use object pointer]') ;;
    esac
    case $words[2] in
        keys) options+=({-r,--recursive}'[List nested keys]' '--json[Emit a JSON array]') ;;
        check|validate)
            options+=('(-q --quiet --json)'{-q,--quiet}'[Only report errors]'
                      '(-q --quiet --json)--json[Emit JSON Lines]') ;;
        fmt|format) options+=({-w,--write}'[Rewrite in place]') ;;
        get) options+=({-r,--raw}'[Print strings literally]') ;;
        set)
            options+=({-r,--raw}'[Use literal text]' {-w,--write}'[Rewrite in place]') ;;
        to-*|from-*) options+=({-o,--output}'[Write result to file]:destination:_files') ;;
    esac
    _arguments "${options[@]}" '*:input:_files'
}
compdef _jpcl_complete jpcl jpcli
