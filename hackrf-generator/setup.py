#!/usr/bin/env python3
"""
Setup script for CMAS-HackRF
"""

from setuptools import setup, find_packages

with open("README.md", "r") as fh:
    long_description = fh.read()

setup(
    name="cmas-hackrf",
    version="1.0.0",
    author="CMAS-PWS Research Project",
    description="Emergency Alert Broadcast Tool for HackRF One",
    long_description=long_description,
    long_description_content_type="text/markdown",
    packages=find_packages(),
    classifiers=[
        "Development Status :: 4 - Beta",
        "Intended Audience :: Science/Research",
        "Topic :: Security",
        "License :: OSI Approved :: GNU Affero General Public License v3",
        "Programming Language :: Python :: 3",
        "Programming Language :: Python :: 3.8",
        "Programming Language :: Python :: 3.9",
        "Programming Language :: Python :: 3.10",
    ],
    python_requires='>=3.8',
    install_requires=[
        'numpy>=1.21.0',
        'scipy>=1.7.0',
    ],
    extras_require={
        'hackrf': ['python-hackrf>=0.3'],
    },
    entry_points={
        'console_scripts': [
            'cmas-hackrf=cmas_hackrf:main',
        ],
    },
)
