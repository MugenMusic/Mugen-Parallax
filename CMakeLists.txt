# =============================================================================
#  Mugen Visualizer — plugin VST3 audio-reativo
#  Made by Mugen
#
#  Este ficheiro diz ao CMake como compilar o plugin.
#  O GitHub Actions usa-o automaticamente; não precisas de o abrir no Mac.
# =============================================================================
cmake_minimum_required(VERSION 3.25.0)

# --- Opções do SDK que não precisamos (acelera muito a compilação) -----------
option(SMTG_ENABLE_VST3_PLUGIN_EXAMPLES  "Exemplos de plugins da Steinberg" OFF)
option(SMTG_ENABLE_VST3_HOSTING_EXAMPLES "Exemplos de hosts da Steinberg"   OFF)
option(SMTG_ENABLE_VSTGUI_SUPPORT        "VSTGUI (não usado: UI própria)"   OFF)
option(SMTG_CREATE_PLUGIN_LINK           "Link automático para ~/Library"   OFF)
option(SMTG_ENABLE_AUV2_BUILDS           "Versão Audio Unit"                OFF)

# macOS 10.15 (Catalina) ou mais recente
set(CMAKE_OSX_DEPLOYMENT_TARGET "10.15" CACHE STRING "Versão mínima do macOS")

# Onde está o VST3 SDK (o workflow descarrega-o para ./vst3sdk)
set(vst3sdk_SOURCE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/vst3sdk" CACHE PATH "Caminho do VST3 SDK")
if(NOT EXISTS "${vst3sdk_SOURCE_DIR}/CMakeLists.txt")
    message(FATAL_ERROR "VST3 SDK não encontrado em ${vst3sdk_SOURCE_DIR}")
endif()

project(MugenVisualizer
    VERSION 0.0.13
    DESCRIPTION "Visualizador audio-reativo VST3 - Made by Mugen"
    LANGUAGES C CXX
)

if(APPLE)
    enable_language(OBJCXX)
endif()

set(SMTG_VSTGUI_ROOT "${vst3sdk_SOURCE_DIR}")
add_subdirectory(${vst3sdk_SOURCE_DIR} ${PROJECT_BINARY_DIR}/vst3sdk)
smtg_enable_vst3_sdk()

# --- Shader Metal: o ficheiro .metal é embutido no binário como texto --------
set(MV_SHADER_FILE "${CMAKE_CURRENT_SOURCE_DIR}/resource/visuals.metal")
file(READ "${MV_SHADER_FILE}" MV_METAL_SOURCE)
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${MV_SHADER_FILE}")
configure_file(
    "${CMAKE_CURRENT_SOURCE_DIR}/cmake/shader_source.h.in"
    "${CMAKE_CURRENT_BINARY_DIR}/generated/shader_source.h"
    @ONLY
)

# --- Ficheiros de código ------------------------------------------------------
set(mv_sources
    ${vst3sdk_SOURCE_DIR}/public.sdk/source/vst/vstsinglecomponenteffect.cpp
    ${vst3sdk_SOURCE_DIR}/public.sdk/source/vst/vstsinglecomponenteffect.h
    source/version.h
    source/pluginids.h
    source/params.h
    source/params.cpp
    source/presets.h
    source/presets.cpp
    source/imagepalette.h
    source/imagepalette.cpp
    source/randomizer.h
    source/randomizer.cpp
    source/geometry.h
    source/geometry.cpp
    source/dsp/fft.h
    source/dsp/audioanalyzer.h
    source/dsp/audioanalyzer.cpp
    source/shared/visualframe.h
    source/shared/triplebuffer.h
    source/plugin.h
    source/plugin.cpp
    source/factory.cpp
    source/ui/visualview.h
)

if(APPLE)
    list(APPEND mv_sources source/ui/visualview_mac.mm)
endif()

set(target MugenVisualizer)
smtg_add_vst3plugin(${target} ${mv_sources})
smtg_target_configure_version_file(${target})

target_compile_features(${target} PUBLIC cxx_std_17)
target_include_directories(${target} PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/source
    ${CMAKE_CURRENT_BINARY_DIR}/generated
)
target_link_libraries(${target} PRIVATE sdk)

if(APPLE)
    set_source_files_properties(source/ui/visualview_mac.mm
        PROPERTIES COMPILE_FLAGS "-fobjc-arc"
    )
    target_link_libraries(${target} PRIVATE
        "-framework Cocoa"
        "-framework Metal"
        "-framework MetalKit"
        "-framework QuartzCore"
    )
    smtg_target_set_bundle(${target}
        BUNDLE_IDENTIFIER "com.mugen.vst3.mugenvisualizer"
        INFOPLIST "${CMAKE_CURRENT_SOURCE_DIR}/resource/Info.plist"
        COMPANY_NAME "Mugen"
    )
endif()
