cmake_minimum_required(VERSION 3.22)
project(fleety LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

option(FLEETY_DEBUG "Allow 127.0.0.1 and read the FLEET_DEBUG variables" OFF)
option(BUILD_TESTING "Build the tests" OFF)
set(FLEETY_VERSION "dev" CACHE STRING "Shown by fleety --version")

find_package(Qt6 6.5 REQUIRED COMPONENTS Core DBus Gui Network Qml Quick QuickControls2 WebSockets Widgets)
find_package(Qt6Keychain REQUIRED)
find_package(KF6ColorScheme REQUIRED)
find_package(KF6DBusAddons REQUIRED)
find_package(KF6Kirigami REQUIRED)
find_package(KF6StatusNotifierItem REQUIRED)
find_package(KF6WindowSystem REQUIRED)
find_package(LayerShellQt REQUIRED)
qt_standard_project_setup(REQUIRES 6.5)

file(CONFIGURE OUTPUT version.h CONTENT "#pragma once\n#define FLEETY_VERSION \"@FLEETY_VERSION@\"\n" @ONLY)

qt_add_library(fleetycore STATIC
  src/agentclient.cpp src/agentclient.h src/agentproblem.cpp src/agentproblem.h src/appimage.cpp src/appimage.h src/aiusage.cpp src/aiusage.h
  src/dates.cpp src/dates.h src/fleetmodel.cpp src/fleetmodel.h src/historystore.cpp src/historystore.h
  src/items.cpp src/items.h src/links.cpp src/links.h src/localagent.cpp src/localagent.h src/machine.cpp src/machine.h
  src/machinestate.cpp src/machinestate.h src/pairing.cpp src/pairing.h src/palette.cpp src/palette.h src/poller.h
  src/processorder.cpp src/processorder.h src/sample.cpp src/sample.h src/settings.h src/setup.cpp src/setup.h src/source.h
  src/timeseries.cpp src/timeseries.h src/tokenusage.cpp src/tokenusage.h src/units.cpp src/units.h src/vault.cpp src/vault.h)
target_include_directories(fleetycore PUBLIC src ${CMAKE_CURRENT_BINARY_DIR})
target_link_libraries(fleetycore PUBLIC Qt6::Core Qt6::Gui Qt6::Network Qt6::Quick Qt6::WebSockets PRIVATE Qt6::DBus qt6keychain)
target_compile_options(fleetycore PUBLIC -Wall -Wextra)
if(FLEETY_DEBUG OR BUILD_TESTING)
  target_compile_definitions(fleetycore PUBLIC FLEETY_DEBUG)
endif()

qt_add_executable(fleety
  src/debug.cpp src/debug.h src/main.cpp src/session.cpp src/session.h src/tray.cpp src/tray.h src/visibility.cpp src/visibility.h)
file(GLOB qml RELATIVE ${CMAKE_CURRENT_SOURCE_DIR} CONFIGURE_DEPENDS qml/*.qml)
foreach(file ${qml})
  get_filename_component(name ${file} NAME)
  set_source_files_properties(${file} PROPERTIES QT_RESOURCE_ALIAS ${name})
endforeach()
set_source_files_properties(qml/Theme.qml qml/Words.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)
qt_add_qml_module(fleety URI Fleety VERSION 1.0 QML_FILES ${qml} NO_LINT)
target_link_libraries(fleety PRIVATE fleetycore Qt6::DBus Qt6::Qml Qt6::QuickControls2 Qt6::Widgets KF6::ColorScheme KF6::DBusAddons
  KF6::StatusNotifierItem KF6::WindowSystem LayerShellQt::Interface)

include(GNUInstallDirs)
install(TARGETS fleety RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
install(FILES data/com.sidlakkoju.fleety.desktop DESTINATION ${CMAKE_INSTALL_DATADIR}/applications)
install(FILES data/com.sidlakkoju.fleety.svg DESTINATION ${CMAKE_INSTALL_DATADIR}/icons/hicolor/scalable/apps)
install(FILES data/com.sidlakkoju.fleety-symbolic.svg DESTINATION ${CMAKE_INSTALL_DATADIR}/icons/hicolor/symbolic/apps)

if(BUILD_TESTING)
  enable_testing()
  find_package(Qt6 REQUIRED COMPONENTS Test)
  add_subdirectory(tests)
endif()
