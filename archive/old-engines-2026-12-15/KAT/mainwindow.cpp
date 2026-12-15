#include "mainwindow.h"
#include <QFile>
#include <QTextStream>
#include <QProcess>
#include <QDir>
#include <QNetworkInterface>
#include <QHostInfo>
#include <QDateTime>
#include <QApplication>
#include <QScreen>
#include <QGuiApplication>

MainWindow::MainWindow(QWidget *parent)
    : QMainWindow(parent)
{
    setWindowTitle(QObject::tr("System Information"));
    resize(800, 600);

    QTabWidget *tabs = new QTabWidget(this);
    setCentralWidget(tabs);

    loadSystemInfo();
}

void MainWindow::loadSystemInfo()
{
    // CPU tab
    {
        QTextEdit *cpu = new QTextEdit(this);
        cpu->setReadOnly(true);
        cpu->setPlainText(getCPUInfo());
        tabs->addTab(cpu, QObject::tr("CPU"));
    }

    // Memory tab
    {
        QTextEdit *mem = new QTextEdit(this);
        mem->setReadOnly(true);
        mem->setPlainText(getMemoryInfo());
        tabs->addTab(mem, QObject::tr("Memory"));
    }

    // OS tab
    {
        QTextEdit *os = new QTextEdit(this);
        os->setReadOnly(true);
        os->setPlainText(getOSInfo());
        tabs->addTab(os, QObject::tr("Operating System"));
    }

    // GPU tab
    {
        QTextEdit *gpu = new QTextEdit(this);
        gpu->setReadOnly(true);
        gpu->setPlainText(getGPUInfo());
        tabs->addTab(gpu, QObject::tr("GPU"));
    }

    // Disk tab
    {
        QTextEdit *disk = new QTextEdit(this);
        disk->setReadOnly(true);
        disk->setPlainText(getDiskInfo());
        tabs->addTab(disk, QObject::tr("Disk"));
    }

    // Uptime tab
    {
        QTextEdit *up = new QTextEdit(this);
        up->setReadOnly(true);
        up->setPlainText(getUptimeInfo());
        tabs->addTab(up, QObject::tr("Uptime"));
    }

    // Hostname tab
    {
        QTextEdit *hn = new QTextEdit(this);
        hn->setReadOnly(true);
        hn->setPlainText(getHostnameInfo());
        tabs->addTab(hn, QObject::tr("Hostname & Network"));
    }

    // Kernel tab
    {
        QTextEdit *kern = new QTextEdit(this);
        kern->setReadOnly(true);
        kern->setPlainText(getKernelInfo());
        tabs->addTab(kern, QObject::tr("Kernel"));
    }

    // Shell tab
    {
        QTextEdit *sh = new QTextEdit(this);
        sh->setReadOnly(true);
        sh->setPlainText(getShellInfo());
        tabs->addTab(sh, QObject::tr("Shell & Environment"));
    }
}

QString MainWindow::getCPUInfo()
{
    QString result;
    QFile file("/proc/cpuinfo");
    if (file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        QTextStream in(&file);
        result = in.readAll();
        file.close();
    } else {
        result = QObject::tr("Could not read /proc/cpuinfo");
    }

    // Also add logical processor count
    int cores = QSysInfo::logicalProcessorCount();
    int threads = QSysInfo::threadProcessorCount();
    result += "\n---\n";
    result += QObject::tr("Logical processors: %1\n").arg(cores);
    result += QObject::tr("Thread processors: %1\n").arg(threads);
    result += QObject::tr("Product name: %1\n").arg(QSysInfo::productName());
    result += QObject::tr("Build key: %1\n").arg(QSysInfo::buildKey());

    return result;
}

QString MainWindow::getMemoryInfo()
{
    QString result;
    QFile file("/proc/meminfo");
    if (file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        QTextStream in(&file);
        result = in.readAll();
        file.close();
    } else {
        result = QObject::tr("Could not read /proc/meminfo");
    }

    return result;
}

QString MainWindow::getOSInfo()
{
    QString result;

    // Read /etc/os-release
    QFile file("/etc/os-release");
    if (file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        QTextStream in(&file);
        QString line;
        while (in.readLineInto(&line)) {
            if (line.startsWith("NAME=")) {
                line.remove(0, 5);
                line.remove('"');
                result += QObject::tr("OS: %1\n").arg(line);
            } else if (line.startsWith("VERSION=")) {
                line.remove(0, 8);
                line.remove('"');
                result += QObject::tr("Version: %1\n").arg(line);
            } else if (line.startsWith("ID=")) {
                line.remove(0, 3);
                line.remove('"');
                result += QObject::tr("ID: %1\n").arg(line);
            } else if (line.startsWith("PRETTY_NAME=")) {
                line.remove(0, 12);
                line.remove('"');
                result += QObject::tr("Pretty Name: %1\n").arg(line);
            }
        }
        file.close();
    } else {
        result += QObject::tr("Could not read /etc/os-release\n");
    }

    result += QObject::tr("Platform: %1\n").arg(QSysInfo::productType());
    result += QObject::tr("Build: %1\n").arg(QSysInfo::productVersion());

    return result;
}

QString MainWindow::getGPUInfo()
{
    QString result;

    // Try lspci for GPU info
    QProcess lspci;
    lspci.start("lspci", QStringList() << "-v" << "-s" << "01:00.0");
    lspci.waitForFinished();
    QString gpuOutput = QString::fromLocal8Bit(lspci.readAllStandardOutput());

    if (gpuOutput.isEmpty()) {
        // Try all VGA compatible controllers
        lspci.start("lspci", QStringList() << "-v" << "-nn" << "-d" << "0300:");
        lspci.waitForFinished();
        gpuOutput = QString::fromLocal8Bit(lspci.readAllStandardOutput());
    }

    if (gpuOutput.isEmpty()) {
        // Try to read from /proc/driver/nvidia/gpus if available
        QFile nvidia("/proc/driver/nvidia/gpus/0 information");
        if (nvidia.open(QIODevice::ReadOnly | QIODevice::Text)) {
            QTextStream in(&nvidia);
            result = in.readAll();
            nvidia.close();
        } else {
            result = QObject::tr("No GPU information found.\n"
                                 "Try running: lspci | grep -i vga");
        }
    } else {
        result = QObject::tr("GPU Information:\n") + gpuOutput;
    }

    // Also check for Intel integrated graphics
    QProcess lspci2;
    lspci2.start("lspci", QStringList() << "-nn" << "-d" << "0300:");
    lspci2.waitForFinished();
    QString allVga = QString::fromLocal8Bit(lspci2.readAllStandardOutput());

    if (!allVga.isEmpty() && allVga != gpuOutput) {
        result += "\n--- All VGA Controllers ---\n";
        result += allVga;
    }

    return result;
}

QString MainWindow::getDiskInfo()
{
    QString result;

    // Use QStorageInfo for mount points
    QList<QStorageInfo> mounts = QStorageInfo::mountedVolumes();
    result += QObject::tr("Mount Points:\n\n");

    for (const QStorageInfo &mount : mounts) {
        result += QObject::tr("Device: %1\n").arg(mount.device());
        result += QObject::tr("Mount point: %1\n").arg(mount.mountPoint());
        result += QObject::tr(" File system: %1\n").arg(mount.fileSystemType());
        result += QObject::tr(" Total size: %1\n").arg(formatBytes(mount.totalBytes()));
        result += QObject::tr(" Free space: %1\n").arg(formatBytes(mount.availableBytes()));
        result += QObject::tr(" Used space: %1\n").arg(
                    formatBytes(mount.totalBytes() - mount.availableBytes()));
        result += "\n";
    }

    // Also try fdisk -l for partition info
    QProcess fdisk;
    fdisk.start("sudo", QStringList() << "fdisk" << "-l");
    fdisk.waitForFinished(3000);
    QString fdiskOutput = QString::fromLocal8Bit(fdisk.readAllStandardOutput());

    if (!fdiskOutput.isEmpty()) {
        result += "--- Partition Table (fdisk -l) ---\n";
        result += fdiskOutput;
    }

    // Try lsblk
    QProcess lsblk;
    lsblk.start("lsblk", QStringList() << "-b" << "-o" << "NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT");
    lsblk.waitForFinished(3000);
    QString lsblkOutput = QString::fromLocal8Bit(lsblk.readAllStandardOutput());

    if (!lsblkOutput.isEmpty()) {
        result += "\n--- Block Devices (lsblk) ---\n";
        result += lsblkOutput;
    }

    return result;
}

QString MainWindow::getUptimeInfo()
{
    QString result;

    // Read /proc/uptime
    QFile file("/proc/uptime");
    if (file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        QTextStream in(&file);
        QString line = in.readLine();
        file.close();

        QStringList parts = line.split(' ');
        if (parts.size() >= 2) {
            double uptimeSeconds = parts[0].toDouble();
            int days = int(uptimeSeconds / 86400);
            int hours = int(uptimeSeconds / 3600) % 24;
            int minutes = int(uptimeSeconds / 60) % 60;
            int seconds = int(uptimeSeconds) % 60;

            result += QObject::tr("System Uptime:\n");
            result += QObject::tr("  %1 days, %2 hours, %3 minutes, %4 seconds\n\n")
                          .arg(days).arg(hours).arg(minutes).arg(seconds);
        }
    } else {
        result += QObject::tr("Could not read /proc/uptime\n");
    }

    // Read /proc/loadavg
    QFile loadFile("/proc/loadavg");
    if (loadFile.open(QIODevice::ReadOnly | QIODevice::Text)) {
        QTextStream in(&loadFile);
        QString line = in.readLine();
        loadFile.close();

        QStringList parts = line.split(' ');
        if (parts.size() >= 3) {
            result += QObject::tr("Load Averages:\n");
            result += QObject::tr("  1 min:  %1\n").arg(parts[0]);
            result += QObject::tr("  5 min:  %1\n").arg(parts[1]);
            result += QObject::tr("  15 min: %1\n").arg(parts[2]);
        }
    }

    return result;
}

QString MainWindow::getHostnameInfo()
{
    QString result;

    // Hostname
    result += QObject::tr("Hostname: %1\n").arg(QHostInfo::localHostName());

    // Get all network interfaces
    QList<QNetworkInterface> interfaces = QNetworkInterface::allInterfaces();
    result += QObject::tr("\nNetwork Interfaces:\n");
    result += QObject::tr("------------------------------------------------\n");

    for (const QNetworkInterface &iface : interfaces) {
        result += QObject::tr("\nInterface: %1\n").arg(iface.name());
        result += QObject::tr("  Hardware Address: %1\n").arg(iface.hardwareAddress());
        result += QObject::tr("  Flags: ");
        QNetworkInterface::InterfaceFlags flags = iface.flags();
        if (flags.testFlag(QNetworkInterface::IsUp)) result += "UP ";
        if (flags.testFlag(QNetworkInterface::IsRunning)) result += "RUNNING ";
        if (flags.testFlag(QNetworkInterface::IsLoopback)) result += "LOOPBACK ";
        if (flags.testFlag(QNetworkInterface::IsMulticast)) result += "MULTICAST ";
        result += "\n";

        QList<QNetworkAddressEntry> entries = iface.addressEntries();
        for (const QNetworkAddressEntry &entry : entries) {
            result += QObject::tr("  IP Address: %1\n").arg(entry.ip().toString());
            result += QObject::tr("    Netmask: %1\n").arg(entry.netmask().toString());
            result += QObject::tr("    Broadcast: %1\n").arg(entry.broadcast().toString());
        }
    }

    return result;
}

QString MainWindow::getKernelInfo()
{
    QString result;

    // Read /proc/version
    QFile file("/proc/version");
    if (file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        QTextStream in(&file);
        result = in.readLine();
        file.close();
    } else {
        result = QObject::tr("Could not read /proc/version\n");
    }

    result += QObject::tr("\nKernel Version: %1\n").arg(QSysInfo::kernelVersion());
    result += QObject::tr("Kernel Release: %1\n").arg(QSysInfo::kernelVersion());
    result += QObject::tr("Machine Type: %1\n").arg(QSysInfo::machineHostName());
    result += QObject::tr("Build CPU: %1\n").arg(QSysInfo::buildCpuArch());

    // Try to read /proc/sys/kernel/osrelease
    QFile release("/proc/sys/kernel/osrelease");
    if (release.open(QIODevice::ReadOnly | QIODevice::Text)) {
        QTextStream in(&release);
        result += QObject::tr("\nOS Release: %1\n").arg(in.readLine());
        release.close();
    }

    return result;
}

QString MainWindow::getShellInfo()
{
    QString result;

    // Get current shell
    QString shell = qgetenv("SHELL");
    result += QObject::tr("Default Shell: %1\n").arg(shell.isEmpty() ? QObject::tr("(unknown)") : shell);

    // Environment variables
    result += QObject::tr("\nEnvironment Variables:\n");
    result += QObject::tr("------------------------------------------------\n");

    QMap<QString, QString> envVars;
    envVars["HOME"] = qgetenv("HOME");
    envVars["USER"] = qgetenv("USER");
    envVars["LOGNAME"] = qgetenv("LOGNAME");
    envVars["PATH"] = qgetenv("PATH");
    envVars["LANG"] = qgetenv("LANG");
    envVars["LC_ALL"] = qgetenv("LC_ALL");
    envVars["TERM"] = qgetenv("TERM");
    envVars["DISPLAY"] = qgetenv("DISPLAY");
    envVars["XDG_CURRENT_DESKTOP"] = qgetenv("XDG_CURRENT_DESKTOP");
    envVars["XDG_SESSION_TYPE"] = qgetenv("XDG_SESSION_TYPE");
    envVars["WAYLAND_DISPLAY"] = qgetenv("WAYLAND_DISPLAY");
    envVars["GTK_THEME"] = qgetenv("GTK_THEME");
    envVars["QT_STYLE_OVERRIDE"] = qgetenv("QT_STYLE_OVERRIDE");
    envVars["PROMPT_COMMAND"] = qgetenv("PROMPT_COMMAND");

    for (auto it = envVars.begin(); it != envVars.end(); ++it) {
        result += QObject::tr("%1 = %2\n").arg(it.key(), it.value().isEmpty() ? "(not set)" : it.value());
    }

    return result;
}

QString MainWindow::formatBytes(qint64 bytes)
{
    QStringList units;
    units << "B" << "KiB" << "MiB" << "GiB" << "TiB" << "PiB";

    double size = bytes;
    int unitIndex = 0;

    while (size >= 1024.0 && unitIndex < units.size() - 1) {
        size /= 1024.0;
        unitIndex++;
    }

    return QString("%1 %2").arg(QString::number(size, 'f', 2), units[unitIndex]);
}
