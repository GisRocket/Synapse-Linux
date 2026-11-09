var plasma = getApiVersion(1);

var layout = {
    "desktops": [
        {
            "applets": [
                {
                    "config": {
                        "/": {
                            "popupHeight": "400",
                            "popupWidth": "560"
                        },
                        "/ConfigDialog": {
                            "DialogHeight": "630",
                            "DialogWidth": "810"
                        },
                        "/General": {
                            "showSecondHand": "true"
                        }
                    },
                    "geometry.height": 0,
                    "geometry.width": 0,
                    "geometry.x": 0,
                    "geometry.y": 0,
                    "plugin": "org.kde.plasma.analogclock",
                    "title": "Analog Clock"
                }
            ],
            "config": {
                "/": {
                    "ItemGeometries-1278x798": "",
                    "ItemGeometries-1279x799": "",
                    "ItemGeometries-1280x800": "",
                    "ItemGeometries-1477x923": "Applet-962:1216,16,256,256,0;",
                    "ItemGeometries-1536x809": "",
                    "ItemGeometries-1536x960": "",
                    "ItemGeometries-1600x900": "",
                    "ItemGeometries-1670x879": "",
                    "ItemGeometries-1920x1011": "",
                    "ItemGeometries-954x999": "",
                    "ItemGeometriesHorizontal": "Applet-962:1216,16,256,256,0;",
                    "formfactor": "0",
                    "immutability": "1",
                    "lastScreen": "0",
                    "wallpaperplugin": "org.kde.image"
                },
                "/ConfigDialog": {
                    "DialogHeight": "630",
                    "DialogWidth": "810"
                },
                "/General": {
                    "changedPositions": "{}",
                    "lastResolution": "1477x923",
                    "positions": "{\"1280x800\":[\"1\",\"11\",\"desktop:/Clark Desktop.desktop\",\"0\",\"1\",\"desktop:/Clark Desktop.lnk\",\"0\",\"2\",\"desktop:/firefox.desktop\",\"0\",\"0\"],\"1477x923\":[\"1\",\"13\",\"desktop:/firefox.desktop\",\"0\",\"0\",\"desktop:/Microsoft Edge.desktop\",\"0\",\"2\",\"desktop:/Clark Desktop.lnk\",\"0\",\"2\",\"desktop:/Clark Desktop.desktop\",\"0\",\"1\"],\"1536x809\":[\"1\",\"14\",\"desktop:/firefox.desktop\",\"0\",\"0\",\"desktop:/Clark Desktop.desktop\",\"0\",\"2\",\"desktop:/Clark Desktop.lnk\",\"0\",\"1\"],\"1536x960\":[\"1\",\"14\",\"desktop:/Clark Desktop.desktop\",\"0\",\"1\",\"desktop:/Clark Desktop.lnk\",\"0\",\"2\",\"desktop:/firefox.desktop\",\"0\",\"0\"]}",
                    "sortMode": "-1"
                },
                "/Wallpaper/org.kde.image/General": {
                    "Image": "file:///usr/share/wallpapers/Synapse-Legacy/longhorn-slate-blue.png",
                    "SlidePaths": "/usr/share/wallpapers/"
                }
            },
            "wallpaperPlugin": "org.kde.image"
        }
    ],
    "panels": [
        {
            "alignment": "center",
            "applets": [
                {
                    "config": {
                        "/": {
                            "popupHeight": "520",
                            "popupWidth": "653"
                        },
                        "/ConfigDialog": {
                            "DialogHeight": "630",
                            "DialogWidth": "810"
                        },
                        "/General": {
                            "favoritesPortedToKAstats": "true",
                            "icon": "/usr/share/wallpapers/Synapse-Legacy/synapse-logo.svg",
                            "systemFavorites": "suspend\\,hibernate\\,reboot\\,shutdown"
                        }
                    },
                    "plugin": "org.kde.plasma.kickoff"
                },
                {
                    "config": {
                        "/ConfigDialog": {
                            "DialogHeight": "630",
                            "DialogWidth": "810"
                        }
                    },
                    "plugin": "org.kde.plasma.pager"
                },
                {
                    "config": {
                        "/General": {
                            "launchers": "preferred://filemanager,applications:org.kde.konsole.desktop,applications:systemsettings.desktop,applications:org.kde.discover.desktop,applications:firefox.desktop"
                        }
                    },
                    "plugin": "org.kde.plasma.icontasks"
                },
                {
                    "config": {
                    },
                    "plugin": "org.kde.plasma.marginsseparator"
                },
                {
                    "config": {
                    },
                    "plugin": "org.kde.plasma.systemtray"
                },
                {
                    "config": {
                        "/": {
                            "popupHeight": "454",
                            "popupWidth": "812"
                        },
                        "/Appearance": {
                            "enabledCalendarPlugins": "holidaysevents",
                            "fontWeight": "400",
                            "showWeekNumbers": "true"
                        },
                        "/ConfigDialog": {
                            "DialogHeight": "630",
                            "DialogWidth": "810"
                        }
                    },
                    "plugin": "org.kde.plasma.digitalclock"
                },
                {
                    "config": {
                    },
                    "plugin": "org.kde.plasma.showdesktop"
                }
            ],
            "config": {
                "/": {
                    "formfactor": "2",
                    "immutability": "1",
                    "lastScreen": "0",
                    "wallpaperplugin": "org.kde.image"
                }
            },
            "height": 2.5555555555555554,
            "hiding": "normal",
            "lengthMode": "fill",
            "location": "bottom",
            "maximumLength": 82.05555555555556,
            "minimumLength": 82.05555555555556,
            "offset": 0,
            "opacity": "translucent"
        }
    ],
    "serializationFormatVersion": "1"
}
;

plasma.loadSerializedLayout(layout);
