# What a release builds in. The oldest system Hilltop is for, so the result also runs on newer ones.
FROM ubuntu:24.04
RUN apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
    ca-certificates gcc golang-go libgtk-4-dev libwebkitgtk-6.0-dev pkg-config > /dev/null
# Ubuntu's Go is older than Hilltop needs. It fetches the one GOTOOLCHAIN names, and checks it.
# Make the signed APT index from the finished packages.
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends apt-utils > /dev/null
