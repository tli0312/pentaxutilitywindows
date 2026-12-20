cmake_minimum_required(VERSION 3.20)
project(PentaxProbe LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
# Static C runtime, so the .exe runs without installing the Visual C++ runtime.
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")

add_executable(PentaxProbe PentaxProbe.cpp)
target_compile_definitions(PentaxProbe PRIVATE UNICODE _UNICODE _WIN32_WINNT=0x0A00 WINVER=0x0A00 _CRT_SECURE_NO_WARNINGS)
target_compile_options(PentaxProbe PRIVATE /W4 /permissive- /utf-8)
target_link_libraries(PentaxProbe PRIVATE PortableDeviceGUIDs ole32 oleaut32 setupapi advapi32)
