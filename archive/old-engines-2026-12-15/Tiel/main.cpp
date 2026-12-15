#include <QApplication>
#include <QTimer>
#include <QPixmap>
#include <QDebug>
#include <QLayout>
#include <QScrollArea>
#include <fstream>

#include "mainwindow.h"

int main(int argc, char *argv[])
{
    QApplication app(argc, argv);
    app.setApplicationName("SystemInfo");

    MainWindow w;
    w.resize(560, 640);
    w.show();

    std::ofstream out("/tmp/geo.txt");
    auto dump = [&](std::ofstream &o) {
        o << "window size: " << w.size().width() << "x" << w.size().height() << "\n";
        QWidget *central = w.centralWidget();
        o << "centralWidget: " << central->objectName().toStdString() << " "
          << central->metaObject()->className() << " size " << central->size().width()
          << "x" << central->size().height() << " min " << central->minimumSize().width()
          << "x" << central->minimumSize().height() << "\n";

        QScrollArea *scroll = central ? qobject_cast<QScrollArea *>(central) : nullptr;
        if (scroll) {
            o << "scroll area: " << scroll->size().width() << "x" << scroll->height()
              << " viewport: " << scroll->viewport()->width() << "x" << scroll->viewport()->height() << "\n";
            QWidget *child = scroll->widget();
            o << "  child: " << (child ? child->metaObject()->className() : "null")
              << " size " << (child ? child->width() : -1) << "x"
              << (child ? child->height() : -1)
              << " resizable=" << scroll->widgetResizable() << "\n";
            if (child && child->layout()) {
                QLayout *l = child->layout();
                o << "  layout hint: " << l->sizeHint().width() << "x" << l->sizeHint().height()
                  << " min " << l->minimumSize().width() << "x" << l->minimumSize().height()
                  << " count " << l->count() << "\n";
                QLayoutItem *it;
                int idx = 0;
                while ((it = l->itemAt(idx++))) {
                    if (it->widget()) {
                        o << "   [" << idx << "] " << it->widget()->metaObject()->className()
                          << " geo(" << it->geometry().x() << "," << it->geometry().y() << ")"
                          << it->geometry().width() << "x" << it->geometry().height()
                          << " hint(" << it->widget()->sizeHint().width() << "x"
                          << it->widget()->sizeHint().height() << ")\n";
                    } else if (it->layout()) {
                        o << "   [" << idx << "] sublayout hint("
                          << it->layout()->sizeHint().width() << "x"
                          << it->layout()->sizeHint().height() << ")\n";
                    } else {
                        o << "   [" << idx << "] stretch spacer\n";
                    }
                }
            }
        }
    };

    QTimer::singleShot(1200, [&]() {
        dump(out);
        out.flush();
        out.close();
        QPixmap img = w.grab();
        img.save("/tmp/shot.png", "PNG");
        qDebug() << "grab ok" << img.size() << "-> /tmp/geo.txt written";
        QApplication::quit();
    });

    return app.exec();
}
