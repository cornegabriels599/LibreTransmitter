import LibreTransmitter
import LoopKit
import LoopKitUI
import os.log
import SwiftUI

private var logger = Logger(forType: "Libre2DirectSetup")

struct Libre2DirectSetup: View {
    @State private var presentableStatus: StatusMessage?
    @State private var showPairingInfo = false
    @State private var isPairing = false
    @State private var pairingInfo = SensorPairingInfo()
    @State private var pairingPhase: SensorPairingPhase = .scanning

    @ObservedObject public var cancelNotifier: GenericObservableObject
    @ObservedObject public var saveNotifier: GenericObservableObject

    let pairingService: SensorPairingProtocol

    func pairSensor() {
        pairingService.onCancel = {
            DispatchQueue.main.async {
                isPairing = false
            }
        }

        showPairingInfo = false
        isPairing = true

        do {
            try pairingService.pairSensor()
        } catch {
            present(error)
        }
    }


    func receivePairingInfo(_ info: SensorPairingInfo) {
        pairingInfo = info

        isPairing = false
        showPairingInfo = true

        // calibrationdata must always be extracted from the full nfc scan
        guard let calibrationData = info.calibrationData else {
            present(PairingError.noSensorData)
            return
        }
        do {
            do {
                try KeychainManager.standard.setLibreNativeCalibrationData(calibrationData)
            } catch {
                NotificationHelper.sendCalibrationNotification(.invalidCalibrationData)
                return
            }
            // here we assume success, data is not changed,
            // and we trust that the remote endpoint returns correct data for the sensor

            NotificationHelper.sendCalibrationNotification(.success)

            UserDefaults.standard.calibrationMapping = CalibrationToSensorMapping(
                uuid: info.uuid,
                reverseFooterCRC: calibrationData.isValidForFooterWithReverseCRCs
            )
        }

        let max = info.sensorData?.maxMinutesWearTime ?? 0

        let sensor = Sensor(
            uuid: info.uuid,
            patchInfo: info.patchInfo,
            maxAge: max,
            sensorName: info.sensorName,
            macAddress: info.macAddress,
            keyIndex: info.keyIndex,
            streamingAuthData: info.streamingAuthData
        )
        PendingLibre2ActivationStore().clearIfDifferentSensor(from: info.uuid)
        UserDefaults.standard.preSelectedSensor = sensor

        SelectionState.shared.selectedUID = pairingInfo.uuid

        // only relevant for launch through settings, as selectionstate can be persisted
        // we need to enforce libre2 by removing any selected third party transmitter
        SelectionState.shared.selectedStringIdentifier = nil
        saveNotifier.notify()
        NotificationHelper.sendLibre2DirectFinishedSetupNotifcation()
    }

    private func present(_ error: Error) {
        isPairing = false
        let message = (error as? LocalizedError)?.recoverySuggestion ?? error.localizedDescription
        presentableStatus = StatusMessage(title: error.localizedDescription, message: message)
    }

    func receivePairingError(_ error: Error) {
        isPairing = false
        #if !targetEnvironment(simulator)
        present(error)
        #endif
    }

    var pairingLabel: String {
        switch pairingPhase {
        case .activating:
            return LocalizedString("Activating sensor...", comment: "Libre 2 pairing phase")
        case .sensorRestart:
            return LocalizedString("Waiting for sensor restart...", comment: "Libre 2 pairing phase")
        case .confirmingFRAM:
            return LocalizedString("Confirming sensor state...", comment: "Libre 2 pairing phase")
        case .enablingStreaming:
            return LocalizedString("Enabling Bluetooth streaming...", comment: "Libre 2 pairing phase")
        default:
            return LocalizedString("Pairing...", comment: "Button title for pairing sensor when pairing")
        }
    }

    var cancelButton: some View {
        Button("Cancel") {
            print("cancel button pressed")
            cancelNotifier.notify()
        } // .accentColor(.red)
    }

    var body: some View {
        GuidePage(content: {
            VStack {
                getLeadingImage()
                #if targetEnvironment(simulator)
                SimulatorPairingNotice(pairingService: pairingService)
                #endif
                HStack {
                    InstructionList(instructions: [
                        LocalizedString(
                            "Compatible first-generation European Libre 2 sensors can activate during NFC pairing. Other sensors, including Gen 2, should be activated and warmed up first.",
                            comment: "Label text for step 1 of libre2 setup"
                        ),
                        LocalizedString(
                            "During the 60-minute warmup, sensor readings are paused and Trio shows the remaining time.",
                            comment: "Label text for warmup behavior during libre2 setup"
                        ),
                        LocalizedString(
                            "Disconnect and unpair any other app or device communicating with the sensor via bluetooth.",
                            comment: "Label text for step 2 of libre2 setup"
                        ),
                        LocalizedString(
                            "Keep phone unlocked and your Loop app in the foreground.",
                            comment: "Label text for step 3 of libre2 setup"
                        ),
                        LocalizedString(
                            "The Bluetooth connection will take up to four minutes before it starts working.",
                            comment: "Label text for step 3 of libre2 setup"
                        ),
                    ])
                }
            }

        }) {
            VStack(spacing: 10) {
                Button {
                    pairSensor()
                } label: {
                    if isPairing {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(pairingLabel)
                        }
                    } else {
                        Text(LocalizedString("Pair Sensor", comment: "Button title for pairing sensor"))
                    }
                }
                .actionButtonStyle(.primary)
                .disabled(isPairing)
            }.padding()
        }
        .navigationTitle("Libre 2 Setup")
        .navigationBarBackButtonHidden(true)
        .navigationBarItems(leading: cancelButton) // the pair button does the save process for us! //, trailing: saveButton)
        .onReceive(pairingService.publisher, perform: receivePairingInfo)
        .onReceive(pairingService.errorPublisher, perform: receivePairingError)
        .onReceive(pairingService.phasePublisher) { pairingPhase = $0 }
        .alert(item: $presentableStatus) { status in
            Alert(title: Text(status.title), message: Text(status.message), dismissButton: .default(Text("Got it!")))
        }
    }
}

struct Libre2DirectSetup_Previews: PreviewProvider {
    static var previews: some View {
        Libre2DirectSetup(
            cancelNotifier: GenericObservableObject(),
            saveNotifier: GenericObservableObject(),
            pairingService: MockSensorPairingService()
        )
    }
}
