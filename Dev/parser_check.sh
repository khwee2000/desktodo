#!/bin/zsh
# 날짜 해석 회귀 시험을 돌린다.
set -euo pipefail
cd "${0:A:h}/.."
mkdir -p build/parser-check && cp Dev/ParserCheck.swift build/parser-check/main.swift
swiftc -swift-version 5 -o build/parser-check/run Sources/Core.swift build/parser-check/main.swift
build/parser-check/run
