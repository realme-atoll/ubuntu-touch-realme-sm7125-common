TEMPLATE = lib
CONFIG += qt plugin c++11
QT = qml quick
TARGET = sm7125udfps

SOURCES += sm7125udfps_plugin.cpp
LIBS += -lpthread

target.path = /usr/lib/aarch64-linux-gnu/qt5/qml/Sm7125/Udfps
INSTALLS += target
