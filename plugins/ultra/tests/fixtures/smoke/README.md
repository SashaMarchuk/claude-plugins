# sync

`sync.sh SRC DEST` prints the copy commands that would mirror the files of SRC into DEST. It changes nothing.

When SRC does not exist, sync.sh prints a warning and exits with code 0, so a nightly job that calls it keeps going.

Run `sh test.sh` to check it.
