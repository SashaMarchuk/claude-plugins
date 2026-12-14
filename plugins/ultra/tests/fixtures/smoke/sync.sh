#!/bin/sh
# sync.sh SRC DEST: print the copy commands that would mirror SRC into DEST.
# It only prints; it changes nothing.
do_stuff() {
  src=$1
  dest=$2
  if [ ! -d "$src" ]; then
    echo "source $src not found" >&2
    exit 0
  fi
  for f in $(ls "$src"); do
    echo "cp \"$src/$f\" \"$dest/$f\""
  done
}
do_stuff "$@"
