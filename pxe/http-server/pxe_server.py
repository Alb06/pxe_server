#!/usr/bin/env python3
"""
PXE Server with MAC-based installation control
Prevents infinite reinstallation loops by tracking installation status per MAC address
"""

from flask import Flask, request, jsonify, send_from_directory, Response
from jinja2 import Environment, FileSystemLoader
import json
import os
from datetime import datetime
import logging

# Configure logging
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(levelname)s - %(message)s'
)
logger = logging.getLogger(__name__)

app = Flask(__name__)
DATA_DIR = '/app/data'
TEMPLATE_DIR = '/app/templates'
HTTP_DIR = '/data'

# Initialize Jinja2 environment
jinja_env = Environment(loader=FileSystemLoader(TEMPLATE_DIR))

def load_allowed_macs():
    """Load allowed MAC addresses from configuration file"""
    try:
        with open(f'{DATA_DIR}/allowed-macs.json', 'r') as f:
            return json.load(f)
    except FileNotFoundError:
        logger.error("allowed-macs.json not found")
        return {}

def load_install_status():
    """Load installation status from file"""
    try:
        with open(f'{DATA_DIR}/install-status.json', 'r') as f:
            return json.load(f)
    except FileNotFoundError:
        logger.warning("install-status.json not found, creating empty status")
        return {}

def save_install_status(status):
    """Save installation status to file"""
    with open(f'{DATA_DIR}/install-status.json', 'w') as f:
        json.dump(status, f, indent=2)
    logger.info("Installation status saved")

@app.route('/boot.ipxe', methods=['GET'])
def boot_ipxe():
    """Generate dynamic boot.ipxe script based on MAC address status"""
    mac = request.args.get('mac', '').lower()

    logger.info(f"Boot request from MAC: {mac}")

    # Load allowed MACs and install status
    allowed_macs = load_allowed_macs()
    install_status = load_install_status()

    # Check if MAC is allowed
    if mac not in allowed_macs:
        logger.warning(f"Unknown MAC address: {mac}")
        return Response(
            f"""#!ipxe
echo
echo ===============================================
echo ERROR: Unknown MAC Address
echo ===============================================
echo MAC: {mac}
echo
echo This machine is not authorized for PXE boot.
echo Contact administrator to add this MAC address.
sleep 30
exit
""",
            mimetype='text/plain'
        )

    # Get hostname and status
    hostname = allowed_macs[mac]['hostname']
    status_data = install_status.get(mac, {})
    install_count = status_data.get('install_count', 0)
    allow_reinstall = status_data.get('allow_reinstall', True)

    # Determine if installation should proceed
    if install_count > 0 and not allow_reinstall:
        # Machine already installed, boot from local disk
        status = "already_installed"
        logger.info(f"MAC {mac} ({hostname}): Already installed, booting from local disk")
    else:
        # Installation authorized - mark as started to prevent reinstall loops
        status = "install_authorized"
        logger.info(f"MAC {mac} ({hostname}): Installation authorized (count={install_count}, allow_reinstall={allow_reinstall})")

        # Initialize or update install status
        if mac not in install_status:
            install_status[mac] = {
                'hostname': hostname,
                'install_count': 0,
                'allow_reinstall': False,
                'last_install': None
            }

        # Mark installation as started (prevent future PXE boots)
        install_status[mac]['install_count'] += 1
        install_status[mac]['last_install'] = datetime.now().isoformat()
        install_status[mac]['allow_reinstall'] = False
        install_status[mac]['hostname'] = hostname

        # Save status immediately
        save_install_status(install_status)

        logger.info(f"Installation started for MAC {mac} ({hostname}) - allow_reinstall set to False (count={install_status[mac]['install_count']})")

    # Render template
    try:
        template = jinja_env.get_template('boot.ipxe.template')
        boot_script = template.render(
            mac=mac,
            hostname=hostname,
            status=status
        )
        return Response(boot_script, mimetype='text/plain')
    except Exception as e:
        logger.error(f"Error rendering template: {e}")
        return Response(
            f"""#!ipxe
echo ERROR: Failed to generate boot script
echo {str(e)}
sleep 30
exit
""",
            mimetype='text/plain'
        ), 500

@app.route('/installation-complete', methods=['POST'])
def installation_complete():
    """Mark installation as complete for a MAC address"""
    try:
        data = request.json
        mac = data.get('mac', '').lower()
        hostname = data.get('hostname', 'unknown')

        logger.info(f"Installation complete callback from MAC: {mac} ({hostname})")

        # Load current status
        install_status = load_install_status()

        # Update or create status for this MAC
        if mac not in install_status:
            install_status[mac] = {
                'hostname': hostname,
                'install_count': 0,
                'allow_reinstall': False,
                'last_install': None
            }

        # Increment install count
        install_status[mac]['install_count'] += 1
        install_status[mac]['last_install'] = datetime.now().isoformat()
        install_status[mac]['allow_reinstall'] = False
        install_status[mac]['hostname'] = hostname

        # Save status
        save_install_status(install_status)

        logger.info(f"MAC {mac} marked as installed (count={install_status[mac]['install_count']})")

        return jsonify({
            'status': 'success',
            'mac': mac,
            'hostname': hostname,
            'install_count': install_status[mac]['install_count']
        }), 200

    except Exception as e:
        logger.error(f"Error processing installation-complete: {e}")
        return jsonify({'status': 'error', 'message': str(e)}), 500

@app.route('/allow-reinstall/<mac>', methods=['POST'])
def allow_reinstall(mac):
    """Allow reinstallation for a specific MAC address"""
    mac = mac.lower()

    logger.info(f"Authorizing reinstallation for MAC: {mac}")

    # Load current status
    install_status = load_install_status()

    # Check if MAC exists
    if mac not in install_status:
        logger.warning(f"MAC {mac} not found in install status")
        return jsonify({'status': 'error', 'message': 'MAC address not found'}), 404

    # Set allow_reinstall to True
    install_status[mac]['allow_reinstall'] = True

    # Save status
    save_install_status(install_status)

    logger.info(f"Reinstallation authorized for MAC {mac}")

    return jsonify({
        'status': 'success',
        'mac': mac,
        'message': 'Reinstallation authorized'
    }), 200

@app.route('/disallow-reinstall/<mac>', methods=['POST'])
def disallow_reinstall(mac):
    """Disallow/block reinstallation for a specific MAC address"""
    mac = mac.lower()

    logger.info(f"Blocking reinstallation for MAC: {mac}")

    # Load current status
    install_status = load_install_status()

    # Check if MAC exists
    if mac not in install_status:
        logger.warning(f"MAC {mac} not found in install status")
        return jsonify({'status': 'error', 'message': 'MAC address not found'}), 404

    # Set allow_reinstall to False
    install_status[mac]['allow_reinstall'] = False

    # Save status
    save_install_status(install_status)

    logger.info(f"Reinstallation blocked for MAC {mac}")

    return jsonify({
        'status': 'success',
        'mac': mac,
        'message': 'Reinstallation blocked'
    }), 200

@app.route('/status/<mac>', methods=['GET'])
def check_status(mac):
    """Check installation status for a specific MAC address"""
    mac = mac.lower()

    # Load status
    install_status = load_install_status()
    allowed_macs = load_allowed_macs()

    # Check if MAC is allowed
    if mac not in allowed_macs:
        return jsonify({'status': 'error', 'message': 'MAC address not authorized'}), 404

    # Get status
    status_data = install_status.get(mac, {
        'hostname': allowed_macs[mac]['hostname'],
        'install_count': 0,
        'allow_reinstall': True,
        'last_install': None
    })

    return jsonify({
        'mac': mac,
        'hostname': allowed_macs[mac]['hostname'],
        'ip': allowed_macs[mac]['ip'],
        'install_count': status_data.get('install_count', 0),
        'allow_reinstall': status_data.get('allow_reinstall', True),
        'last_install': status_data.get('last_install', None)
    }), 200

@app.route('/list-macs', methods=['GET'])
def list_macs():
    """List all MAC addresses and their installation status"""
    allowed_macs = load_allowed_macs()
    install_status = load_install_status()

    result = []
    for mac, mac_info in allowed_macs.items():
        status_data = install_status.get(mac, {
            'install_count': 0,
            'allow_reinstall': True,
            'last_install': None
        })

        result.append({
            'mac': mac,
            'hostname': mac_info['hostname'],
            'ip': mac_info['ip'],
            'install_count': status_data.get('install_count', 0),
            'allow_reinstall': status_data.get('allow_reinstall', True),
            'last_install': status_data.get('last_install', None)
        })

    return jsonify(result), 200

@app.route('/ubuntu/<path:filename>')
def serve_ubuntu(filename):
    """Serve static files (ISO, vmlinuz, initrd, autoinstall) - unrestricted during installation"""
    try:
        logger.info(f"Serving file: {filename}")
        return send_from_directory(f'{HTTP_DIR}/ubuntu', filename)
    except Exception as e:
        logger.error(f"Error serving file {filename}: {e}")
        return jsonify({'status': 'error', 'message': 'File not found'}), 404

@app.route('/health', methods=['GET'])
def health():
    """Health check endpoint"""
    return 'OK', 200

@app.route('/', methods=['GET'])
def root():
    """Root endpoint with server information"""
    return jsonify({
        'service': 'PXE Server',
        'version': '1.0.0',
        'status': 'running',
        'endpoints': {
            'boot': '/boot.ipxe?mac=<MAC>',
            'complete': 'POST /installation-complete',
            'status': '/status/<mac>',
            'allow_reinstall': 'POST /allow-reinstall/<mac>',
            'disallow_reinstall': 'POST /disallow-reinstall/<mac>',
            'list': '/list-macs',
            'health': '/health'
        }
    }), 200

if __name__ == '__main__':
    logger.info("Starting PXE Server...")
    logger.info(f"Data directory: {DATA_DIR}")
    logger.info(f"Template directory: {TEMPLATE_DIR}")
    logger.info(f"HTTP directory: {HTTP_DIR}")

    # Verify required files exist
    if not os.path.exists(f'{DATA_DIR}/allowed-macs.json'):
        logger.error("allowed-macs.json not found!")
    if not os.path.exists(f'{TEMPLATE_DIR}/boot.ipxe.template'):
        logger.error("boot.ipxe.template not found!")

    app.run(host='0.0.0.0', port=8001, debug=False)
