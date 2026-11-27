var plasma = getApiVersion(1);

var layout = {
    "desktops": [
        {
            "applets": [
            ],
            "config": {
                "/": {
                    "ItemGeometries-1278x798": "",
                    "ItemGeometries-1279x799": "",
                    "ItemGeometries-1280x800": "",
                    "ItemGeometries-1477x778": "",
                    "ItemGeometries-1477x923": "",
                    "ItemGeometries-1536x809": "",
                    "ItemGeometries-1536x960": "",
                    "ItemGeometries-1600x900": "",
                    "ItemGeometries-1670x879": "",
                    "ItemGeometries-1920x1011": "",
                    "ItemGeometries-954x999": "",
                    "ItemGeometriesHorizontal": "",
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
                    "positions": "{\"1280x800\":[\"1\",\"11\",\"desktop:/Clark Desktop.desktop\",\"0\",\"1\",\"desktop:/Clark Desktop.lnk\",\"0\",\"2\",\"desktop:/firefox.desktop\",\"0\",\"0\"],\"1477x778\":[\"1\",\"13\",\"desktop:/Microsoft Edge.desktop\",\"0\",\"2\",\"desktop:/Clark Desktop.lnk\",\"0\",\"2\",\"desktop:/Clark Desktop.desktop\",\"0\",\"1\",\"desktop:/firefox.desktop\",\"0\",\"0\"],\"1477x923\":[\"1\",\"13\",\"desktop:/firefox.desktop\",\"0\",\"0\",\"desktop:/Microsoft Edge.desktop\",\"0\",\"2\",\"desktop:/Clark Desktop.lnk\",\"0\",\"2\",\"desktop:/Clark Desktop.desktop\",\"0\",\"1\"],\"1536x809\":[\"1\",\"14\",\"desktop:/firefox.desktop\",\"0\",\"0\",\"desktop:/Clark Desktop.desktop\",\"0\",\"2\",\"desktop:/Clark Desktop.lnk\",\"0\",\"1\"],\"1536x960\":[\"1\",\"14\",\"desktop:/Clark Desktop.desktop\",\"0\",\"1\",\"desktop:/Clark Desktop.lnk\",\"0\",\"2\",\"desktop:/firefox.desktop\",\"0\",\"0\"]}",
                    "sortMode": "-1"
                },
                "/Wallpaper/org.kde.image/General": {
                    "Image": "file:///usr/share/wallpapers/Synapse-Legacy/ubuntu-light.jpg",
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
                        "/ConfigDialog": {
                            "DialogHeight": "630",
                            "DialogWidth": "810"
                        },
                        "/General": {
                            "customButtonImage": "synapse-logo",
                            "favoritesPortedToKAstats": "true",
                            "useCustomButtonImage": "true"
                        }
                    },
                    "plugin": "org.kde.plasma.icontasks"
                },
                {
                    "config": {
                        "/ConfigDialog": {
                            "DialogHeight": "630",
                            "DialogWidth": "810"
                        },
                        "/General": {
                            "launchers": "preferred://filemanager,applications:org.kde.konsole.desktop,applications:systemsettings.desktop,applications:org.kde.discover.desktop,applications:firefox.desktop,applications:floorp.desktop"
                        }
                    },
                    "plugin": "org.kde.plasma.panelspacer"
                },
                {
                    "config": {
                        "/ConfigDialog": {
                            "DialogHeight": "630",
                            "DialogWidth": "810"
                        },
                        "/General": {
                            "icon": "file:///usr/share/pixmaps/synapse-logo.svg",
                            "customButtonImage": "file:///usr/share/pixmaps/synapse-logo.svg",
                            "favoritesPortedToKAstats": "true",
                            "useCustomButtonImage": "true"
                        }
                    },
                    "plugin": "org.kde.plasma.kickerdash"
                },
                {
                    "config": {
                    },
                    "plugin": "org.kde.plasma.marginsseparator"
                }
            ],
            "config": {
                "/": {
                    "formfactor": "3",
                    "immutability": "1",
                    "lastScreen": "0",
                    "wallpaperplugin": "org.kde.image"
                }
            },
            "height": 2.7777777777777777,
            "hiding": "normal",
            "lengthMode": "fill",
            "location": "left",
            "maximumLength": 51.27777777777778,
            "minimumLength": 51.27777777777778,
            "offset": 0,
            "opacity": "translucent"
        },
        {
            "alignment": "left",
            "applets": [
                {
                    "config": {
                        "/ConfigDialog": {
                            "DialogHeight": "630",
                            "DialogWidth": "810"
                        }
                    },
                    "plugin": "org.kde.windowtitle"
                },
                {
                    "config": {
                    },
                    "plugin": "org.kde.plasma.panelspacer"
                },
                {
                    "config": {
                    },
                    "plugin": "org.kde.plasma.marginsseparator"
                },
                {
                    "config": {
                        "/": {
                            "popupHeight": "400",
                            "popupWidth": "560"
                        },
                        "/Appearance": {
                            "dateFormat": "longDate"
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
                    "plugin": "org.kde.plasma.panelspacer"
                },
                {
                    "config": {
                    },
                    "plugin": "org.kde.plasma.systemtray"
                },
                {
                    "config": {
                        "/": {
                            "popupHeight": "438",
                            "popupWidth": "333"
                        }
                    },
                    "plugin": "Plasma.Flex.Hub"
                },
                {
                    "config": {
                    },
                    "plugin": "org.kde.plasma.showdesktop"
                },
                {
                    "config": {
                    },
                    "plugin": "com.github.kenansalar.plasma-gnome-pager"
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
            "height": 2,
            "hiding": "normal",
            "lengthMode": "fill",
            "location": "top",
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
