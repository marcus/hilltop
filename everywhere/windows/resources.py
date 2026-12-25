#!/usr/bin/env python3
"""Writes what go-winres puts in a program: its icon, its name and version, and what it needs from Windows.

  resources.py VERSION DESCRIPTION ICON FILE    ICON is found from where FILE is
"""
import json, sys

version, description, icon, to = sys.argv[1:]
number = '.'.join((version.split('.') + ['0'] * 4)[:4])
json.dump({
    'RT_GROUP_ICON': {'#3': {'0000': icon}},  # the number Wails looks for
    'RT_MANIFEST': {'#1': {'0409': {
        'identity': {'name': 'Hilltop', 'version': number}, 'description': description, 'minimum-os': 'win10', 'execution-level': 'as invoker',
        'dpi-awareness': 'per monitor v2', 'use-common-controls-v6': True, 'long-path-aware': True}}},
    'RT_VERSION': {'#1': {'0000': {'fixed': {'file_version': number, 'product_version': number}, 'info': {'0409': {
        'FileDescription': description, 'ProductName': 'Hilltop', 'FileVersion': version, 'ProductVersion': version, 'LegalCopyright': 'MIT License'}}}}},
}, open(to, 'w'))
