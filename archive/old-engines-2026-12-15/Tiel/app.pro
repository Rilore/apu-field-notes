QT      = core gui widgets
TARGET    = sysinfo
TEMPLATE  = app
CXXFLAGS += -std=c++17

HEADERS   = mainwindow.h
SOURCES   = main.cpp mainwindow.cpp

CONFIG   += warn_except_nothing
CONFIG   -= app_bundle
