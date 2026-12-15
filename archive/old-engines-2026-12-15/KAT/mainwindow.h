#ifndef MAINWINDOW_H
#define MAINWINDOW_H

#include <QMainWindow>
#include <QTabWidget>
#include <QTextEdit>

class MainWindow : public QMainWindow
{
    Q_OBJECT

public:
    MainWindow(QWidget *parent = nullptr);

private:
    void loadSystemInfo();
    QString getCPUInfo();
    QString getMemoryInfo();
    QString getOSInfo();
    QString getGPUInfo();
    QString getDiskInfo();
    QString getUptimeInfo();
    QString getHostnameInfo();
    QString getKernelInfo();
    QString getShellInfo();
};

#endif // MAINWINDOW_H
