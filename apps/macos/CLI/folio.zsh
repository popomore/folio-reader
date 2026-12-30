#!/bin/zsh -f
# Launch Services must receive file URLs from Terminal so it can grant access to Folio.
app=${0:A:h:h:h}
result=$("$app/Contents/MacOS/Folio" --folio-cli "$PWD" "$@") || exit $?
if [[ $result == $'open\0'* ]]; then
    arguments=("${(@0)result}")
    exec /usr/bin/open "${arguments[@]:1}"
fi
print -r -- "$result"
