FROM debian:trixie
RUN apt-get update && apt-get install -y --no-install-recommends \
  build-essential cmake ninja-build extra-cmake-modules golang-go git ca-certificates curl patchelf squashfs-tools file \
  qt6-base-dev qt6-base-private-dev qt6-declarative-dev qt6-declarative-private-dev qt6-websockets-dev qt6-svg-dev qt6-svg-plugins qt6-wayland \
  qtkeychain-qt6-dev libsecret-1-0 libkirigami-dev libkf6config-dev libkf6colorscheme-dev libkf6dbusaddons-dev libkf6statusnotifieritem-dev libkf6windowsystem-dev \
  liblayershellqtinterface-dev kf6-breeze-icon-theme kde-style-breeze kde-style-breeze-data \
  qml6-module-org-kde-desktop qml6-module-org-kde-kirigami qml6-module-qtquick-controls qml6-module-qtquick-layouts \
  qml6-module-qtquick-shapes qml6-module-qtquick-templates qml6-module-qtquick-window qml6-module-qtqml-workerscript \
  && rm -rf /var/lib/apt/lists/*
ENV LANG=C.UTF-8 GOTOOLCHAIN=auto GOPATH=/cache/go GOCACHE=/cache/go-build GOFLAGS=-modcacherw HOME=/cache
