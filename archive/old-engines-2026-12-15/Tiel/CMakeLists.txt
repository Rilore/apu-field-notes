cmake_minimum_required(3.14)
project(SystemInfo LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(Qt6 REQUIRED COMPONENTS Core Gui Widgets)

add_executable(sysinfo
    main.cpp
    mainwindow.cpp
    mainwindow.h
)

target_link_libraries(sysinfo PRIVATE
    Qt::Core
    Qt::Gui
    Qt::Widgets
)
