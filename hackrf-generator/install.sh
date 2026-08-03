#!/bin/bash
#
# CMAS-HackRF Installation Script
#

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}  CMAS-HackRF Installer${NC}"
echo -e "${BLUE}========================================${NC}"
echo ""

# Check if running as root
if [ "$EUID" -eq 0 ]; then 
   echo -e "${YELLOW}Warning: Running as root${NC}"
fi

# Detect OS
if [ -f /etc/os-release ]; then
    . /etc/os-release
    OS=$NAME
else
    OS=$(uname -s)
fi

echo -e "${BLUE}Detected OS: $OS${NC}"

# Update package lists
echo -e "\n${BLUE}[1/5] Updating package lists...${NC}"
if command -v apt-get &> /dev/null; then
    sudo apt-get update
elif command -v yum &> /dev/null; then
    sudo yum update
elif command -v pacman &> /dev/null; then
    sudo pacman -Sy
fi

# Install system dependencies
echo -e "\n${BLUE}[2/5] Installing system dependencies...${NC}"
if command -v apt-get &> /dev/null; then
    sudo apt-get install -y \
        python3 \
        python3-pip \
        python3-numpy \
        python3-scipy \
        hackrf \
        libhackrf-dev \
        cmake \
        build-essential \
        libusb-1.0-0-dev
elif command -v yum &> /dev/null; then
    sudo yum install -y \
        python3 \
        python3-pip \
        numpy \
        scipy \
        hackrf \
        hackrf-devel \
        cmake \
        gcc \
        gcc-c++ \
        libusb-devel
fi

# Install Python packages
echo -e "\n${BLUE}[3/5] Installing Python packages...${NC}"
pip3 install --user -r requirements.txt || pip3 install -r requirements.txt

# Try to install python-hackrf
echo -e "\n${BLUE}[4/5] Installing python-hackrf...${NC}"
if ! python3 -c "import python_hackrf" 2>/dev/null; then
    echo "python-hackrf not found, attempting to install from source..."
    
    # Create temp directory
    TMPDIR=$(mktemp -d)
    cd "$TMPDIR"
    
    # Clone hackrf repository
    git clone --depth 1 https://github.com/greatscottgadgets/hackrf.git || {
        echo -e "${YELLOW}Could not clone hackrf repo. You may need to install python-hackrf manually.${NC}"
    }
    
    if [ -d "hackrf" ]; then
        cd hackrf/host/python
        pip3 install --user . || pip3 install .
    fi
    
    # Cleanup
    cd /
    rm -rf "$TMPDIR"
else
    echo -e "${GREEN}python-hackrf already installed${NC}"
fi

# Setup udev rules
echo -e "\n${BLUE}[5/5] Setting up udev rules...${NC}"
if [ ! -f /etc/udev/rules.d/53-hackrf.rules ]; then
    echo 'ATTR{idVendor}=="1d50", ATTR{idProduct}=="6089", SYMLINK+="hackrf-one-%k", MODE="660", TAG+="uaccess"' | sudo tee /etc/udev/rules.d/53-hackrf.rules
    sudo udevadm control --reload-rules
    sudo udevadm trigger
    echo -e "${GREEN}Udev rules installed${NC}"
else
    echo -e "${GREEN}Udev rules already present${NC}"
fi

# Verify installation
echo -e "\n${BLUE}Verifying installation...${NC}"
if command -v hackrf_info &> /dev/null; then
    echo -e "${GREEN}✓ hackrf_info found${NC}"
else
    echo -e "${YELLOW}⚠ hackrf_info not found - you may need to install HackRF tools${NC}"
fi

if python3 -c "import numpy" 2>/dev/null; then
    echo -e "${GREEN}✓ numpy installed${NC}"
else
    echo -e "${RED}✗ numpy not found${NC}"
fi

if python3 -c "import scipy" 2>/dev/null; then
    echo -e "${GREEN}✓ scipy installed${NC}"
else
    echo -e "${RED}✗ scipy not found${NC}"
fi

if python3 -c "import python_hackrf" 2>/dev/null; then
    echo -e "${GREEN}✓ python_hackrf installed${NC}"
else
    echo -e "${YELLOW}⚠ python_hackrf not found - install manually if needed${NC}"
fi

# Test import of our modules
echo ""
echo -e "${BLUE}Testing CMAS-HackRF modules...${NC}"
cd "$(dirname "$0")"
if python3 -c "from sib12_encoder import SIB12Encoder; from lte_generator import LTEDownlinkGenerator; from hackrf_tx import HackRFTransmitter" 2>/dev/null; then
    echo -e "${GREEN}✓ All modules load correctly${NC}"
else
    echo -e "${YELLOW}⚠ Module test failed - check dependencies${NC}"
fi

echo ""
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}  Installation Complete!${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""
echo "Usage:"
echo "  Interactive mode: sudo python3 cmas_hackrf.py -i"
echo "  CLI mode: sudo python3 cmas_hackrf.py --type presidential -m 'TEST ALERT'"
echo ""
echo -e "${RED}Remember: Only operate in a Faraday cage!${NC}"
