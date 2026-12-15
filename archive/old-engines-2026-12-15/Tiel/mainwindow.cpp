#include "mainwindow.h"

#include <QFile>
#include <QLayout>
#include <QScrollArea>
#include <QVBoxLayout>
#include <QDateTime>
#include <QTextStream>
#include <QRegularExpression>
#include <cstdio>
#include <cstdlib>
#include <ctime>

namespace
{
    QStringList linesOf(const QString &path)
    {
        QStringList out;
        QFile f(path);
        if (f.open(QIODevice::ReadOnly | QIODevice::Text)) {
            QTextStream in(&f);
            while (!in.atEnd()) {
                QString ln = in.readLine();
                if (!ln.trimmed().isEmpty())
                    out << ln;
            }
        }
        return out;
    }

    QString trim(const QString &s) { return s.trimmed(); }
}

// ---------------------------------------------------------------------------

MainWindow::MainWindow(QWidget *parent) : QMainWindow(parent)
{
    QWidget *central = new QWidget(this);
    QVBoxLayout *main = new QVBoxLayout(central);

    QLabel *title = new QLabel(tr("System Information"));
    title->setStyleSheet("font-size: 20px; font-weight: bold;");
    main->addWidget(title);

    mTitle1 = new QLabel(tr("CPU"));
    mTitle2 = new QLabel(tr("Memory"));
    mTitle3 = new QLabel(tr("System"));
    for (QLabel *t : {mTitle1, mTitle2, mTitle3}) {
        t->setStyleSheet("font-size: 15px; font-weight: bold; margin-top: 6px;");
        main->addWidget(t);
    }

    const QStringList keys = {"Model", "Cores", "Usage",
                              "Total RAM", "Used", "Free",
                              "Uptime", "Load avg", "OS", "Kernel", "Time"};
    for (const QString &key : keys) {
        QHBoxLayout *row = new QHBoxLayout();
        QLabel *name = new QLabel(key);
        name->setMinimumWidth(120);
        name->setStyleSheet("font-weight: bold;");
        mRows[key] = new QLabel("—");
        row->addWidget(name);
        row->addWidget(mRows[key]);
        main->addLayout(row);
    }

    main->addStretch();

    QScrollArea *scroll = new QScrollArea(this);
    scroll->setWidget(central);
    scroll->setWidgetResizable(true);
    scroll->setStyleSheet("border: none;");
    setCentralWidget(scroll);

    // capture a fresh CPU snapshot to compute usage on the first timer tick
    QStringList stat0 = linesOf("/proc/stat");
    if (!stat0.isEmpty()) {
        auto fields = stat0.first().split(QRegularExpression(R"(\s+)"), Qt::SkipEmptyParts);
        quint64 total = 0;
        for (int i = 1; i < fields.size(); ++i)
            total += fields[i].toULongLong();
        mPrevTotal = total;
        mPrevIdle  = fields[3].toULongLong() + fields[4].toULongLong(); // idle + iowait
    }

    mTimer.connect(&mTimer, &QTimer::timeout, this, &MainWindow::refreshTimer);
    mTimer.start(1000); // refresh volatile values (CPU/RAM/time) every second

    refresh();
}

// ---------------------------------------------------------------------------

void MainWindow::refresh()
{
    mRows["Model"]->setText(cpuModel());
    mRows["Cores"]->setText(QString("%1 (%2)").arg(cpuCoreCount()).arg(cpuCount()));

    Mem mem = memInfo();
    mRows["Total RAM"]->setText(tr("%1 GB").arg(mem.total / 1024.0 / 1024.0, 0, 'f', 1));
    mRows["Used"]->setText(tr("%1 GB (%2%)")
        .arg((mem.total - mem.available) / 1024.0 / 1024.0, 0, 'f', 1)
        .arg(100.0 * (mem.total - mem.available) / mem.total, 0, 'f', 1));
    mRows["Free"]->setText(tr("%1 GB").arg(mem.available / 1024.0 / 1024.0, 0, 'f', 1));

    mRows["OS"]->setText(QSysInfo::prettyProductName());
    mRows["Kernel"]->setText(QSysInfo::kernelVersion());

    QStringList up = linesOf("/proc/uptime");
    if (!up.isEmpty()) {
        int secs = up.first().split(' ').first().toInt();
        mRows["Uptime"]->setText(tr("%1 h %2 min").arg(secs / 3600).arg((secs % 3600) / 60));
    }

    QStringList load = linesOf("/proc/loadavg");
    if (!load.isEmpty())
        mRows["Load avg"]->setText(load.first().split(' ', Qt::SkipEmptyParts).mid(0, 3).join(", "));

    mRows["Time"]->setText(QDateTime::currentDateTime().toString("dd.MM.yyyy HH:mm:ss"));
}

void MainWindow::refreshTimer()
{
    // CPU usage: compare /proc/stat snapshot to the previous one.
    QStringList cur = linesOf("/proc/stat");
    double pct = -1.0;
    if (!cur.isEmpty()) {
        quint64 total = 0;
        QStringList parts = cur.first().split(QRegularExpression(R"(\s+)"), Qt::SkipEmptyParts);
        for (int i = 1; i < parts.size(); ++i)
            total += parts[i].toULongLong();
        quint64 idle = parts[3].toULongLong() + parts[4].toULongLong();
        quint64 dTotal = total - mPrevTotal;
        quint64 dIdle  = idle - mPrevIdle;
        if (dTotal > 0)
            pct = 100.0 * static_cast<double>(dTotal - dIdle) / static_cast<double>(dTotal);
        mPrevTotal = total;
        mPrevIdle  = idle;
    }

    mRows["Usage"]->setText(pct < 0 ? tr("n/a") : QString("%1%").arg(pct, 0, 'f', 1));
    mRows["Time"]->setText(QDateTime::currentDateTime().toString("dd.MM.yyyy HH:mm:ss"));
}

// ---------------------------------------------------------------------------

QString MainWindow::cpuModel() const
{
    for (const QString &ln : linesOf("/proc/cpuinfo")) {
        if (ln.startsWith("model name", Qt::CaseInsensitive)) {
            auto parts = ln.split(':');
            if (parts.size() >= 2)
                return trim(parts[1]);
        }
    }
    return tr("(unknown)");
}

int MainWindow::cpuCount() const
{
    int n = 0;
    for (const QString &ln : linesOf("/proc/cpuinfo"))
        if (ln.startsWith("processor", Qt::CaseInsensitive))
            ++n;
    return n;
}

int MainWindow::cpuCoreCount() const
{
    for (const QString &ln : linesOf("/proc/cpuinfo")) {
        if (ln.startsWith("cpu cores", Qt::CaseInsensitive)) {
            auto parts = ln.split(':');
            if (parts.size() >= 2)
                return parts[1].trimmed().toInt();
        }
    }
    return 0;
}

MainWindow::Mem MainWindow::memInfo() const
{
    Mem m{0, 0, 0};
    for (const QString &ln : linesOf("/proc/meminfo")) {
        if (ln.startsWith("MemTotal:"))
            m.total   = ln.split(':', Qt::SkipEmptyParts).last().trimmed().toULongLong();
        else if (ln.startsWith("MemAvailable:"))
            m.available = ln.split(':', Qt::SkipEmptyParts).last().trimmed().toULongLong();
    }
    m.free_ = m.available;
    return m;
}


