#ifndef MAINWINDOW_H
#define MAINWINDOW_H

#include <QMainWindow>
#include <QLabel>
#include <QTimer>
#include <QMap>
#include <QStringList>

class MainWindow : public QMainWindow
{
    Q_OBJECT

public:
    explicit MainWindow(QWidget *parent = nullptr);

private:
    void refresh();                 // fill everything (called at startup)
    void refreshTimer();            // update volatile counters (CPU/RAM/time)

    QString cpuModel() const;
    int cpuCount() const;
    int cpuCoreCount() const;

    struct Mem {
        unsigned long total;
        unsigned long free_;
        unsigned long available;
    };
    Mem memInfo() const;

    QLabel *mTitle1 = nullptr;
    QLabel *mTitle2 = nullptr;
    QLabel *mTitle3 = nullptr;

    QMap<QString, QLabel *> mRows; // title -> value label
    QTimer  mTimer;
    unsigned long mPrevTotal = 0;
    unsigned long mPrevIdle  = 0;
};

#endif // MAINWINDOW_H
