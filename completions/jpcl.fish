# completions/jpcl.fish
# Copyright (c) 2026 Clove Twilight
# SPDX-License-Identifier: MIT

for tool in jpcl jpcli
    complete -c $tool -s h -l help -d 'Show usage'
    complete -c $tool -n __fish_use_subcommand -l version -d 'Show version'
    complete -c $tool -n __fish_use_subcommand -f -a 'validate check fmt format get has keys type set to-ini from-ini to-json from-json'
    complete -c $tool -n '__fish_seen_subcommand_from validate check' -s q -l quiet -d 'Only report errors'
    complete -c $tool -n '__fish_seen_subcommand_from validate check' -l json -d 'Emit JSON Lines'
    complete -c $tool -n '__fish_seen_subcommand_from fmt format set' -s w -l write -d 'Rewrite in place'
    complete -c $tool -n '__fish_seen_subcommand_from get set' -s r -l raw -d 'Use literal text'
    complete -c $tool -n '__fish_seen_subcommand_from to-json from-json to-yaml from-yaml to-toml from-toml to-ini from-ini' -s o -l output -r -d 'Write result to file'
    complete -c $tool -n '__fish_seen_subcommand_from keys type has get set' -l pointer -d 'Use object pointer'
    complete -c $tool -n '__fish_seen_subcommand_from keys' -l json -d 'Emit a JSON array'
    complete -c $tool -n '__fish_seen_subcommand_from keys' -s r -l recursive -d 'List nested keys'
    if test "$tool" = jpcli; or test "$JPCL_EXTENDED" = 1
        complete -c $tool -n __fish_use_subcommand -f -a 'to-yaml from-yaml to-toml from-toml'
    end
end
