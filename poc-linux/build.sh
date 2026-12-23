#!/bin/sh
set -e; cd "$(dirname "$0")"; L=/usr/lib/x86_64-linux-gnu
gcc -O2 -Wall -Wno-deprecated-declarations -o engine/agent engine/agent.c -lX11 $L/libXcomposite.so.1 $L/libXdamage.so.1 $L/libXtst.so.6 -lz
gcc -O2 -Wall -o engine/viewer engine/viewer.c -lX11 -lz
gcc -O2 -Wall -o test/poke test/poke.c -lX11 $L/libXtst.so.6
javac -encoding UTF-8 -d demo/classes demo/*.java
