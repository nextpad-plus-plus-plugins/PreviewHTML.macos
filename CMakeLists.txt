cmake_minimum_required(VERSION 3.20)
set(CMAKE_OSX_DEPLOYMENT_TARGET "11.0" CACHE STRING "Minimum macOS version")
set(CMAKE_OSX_ARCHITECTURES "arm64;x86_64" CACHE STRING "Universal binary")

project(PreviewHTML VERSION 1.0.0 LANGUAGES CXX OBJCXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_OBJCXX_STANDARD 17)

set(NPP_MACOS_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../notepad-plus-plus-macos"
    CACHE PATH "Path to the notepad-plus-plus-macos checkout")

add_library(PreviewHTML SHARED
    src/PvIni.mm
    src/PvFilter.mm
    src/PvPanel.mm
    src/PvPlugin.mm
)
set_target_properties(PreviewHTML PROPERTIES PREFIX "" SUFFIX ".dylib")

target_compile_options(PreviewHTML PRIVATE -fobjc-arc)
target_include_directories(PreviewHTML PRIVATE
    src
    "${NPP_MACOS_ROOT}/src"
    "${NPP_MACOS_ROOT}/scintilla/include"
)

find_library(COCOA_FRAMEWORK Cocoa REQUIRED)
find_library(WEBKIT_FRAMEWORK WebKit REQUIRED)
find_library(UTI_FRAMEWORK UniformTypeIdentifiers REQUIRED)
target_link_libraries(PreviewHTML PRIVATE
    ${COCOA_FRAMEWORK} ${WEBKIT_FRAMEWORK} ${UTI_FRAMEWORK})
target_link_options(PreviewHTML PRIVATE "-Wl,-current_version,${PROJECT_VERSION}")

if(NOT DEFINED NPP_PLUGIN_INSTALL_DIR)
    set(NPP_PLUGIN_INSTALL_DIR
        "$ENV{HOME}/Library/Application Support/Nextpad++/plugins/PreviewHTML")
endif()
install(TARGETS PreviewHTML DESTINATION "${NPP_PLUGIN_INSTALL_DIR}")
install(FILES
    resources/style-v202609.css
    resources/style-dark-v202609.css
    resources/Filters.sample.ini
    resources/Settings.sample.ini
    DESTINATION "${NPP_PLUGIN_INSTALL_DIR}")
