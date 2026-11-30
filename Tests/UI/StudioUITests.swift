import XCTest

final class StudioUITests: XCTestCase {
    @MainActor func testMinimumWindowAndKeyboardInBothAppearances() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleKeyboardUIMode", "3"]
        for appearance in ["light", "dark"] {
            app.launchEnvironment["IMAGESTUDIO_UI_TEST"] = UUID().uuidString
            app.launchEnvironment["IMAGESTUDIO_UI_APPEARANCE"] = appearance
            app.launchEnvironment["IMAGESTUDIO_UI_STUB_GENERATION"] = "1"
            app.launch()
            let window = app.windows.firstMatch
            let composer = app.textViews["composer"].firstMatch
            XCTAssertTrue(composer.waitForExistence(timeout: 10))
            resizeToMinimum(app, window: window)

            app.typeKey("g", modifierFlags: [.command, .option])
            let output = app.staticTexts["Salida"].firstMatch
            XCTAssertTrue(output.waitForExistence(timeout: 5))
            app.typeKey(.tab, modifierFlags: [])
            attachWindow(window, named: "min-\(appearance)-opciones")
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(output.waitForNonExistence(timeout: 5))

            app.typeKey("m", modifierFlags: [.command, .shift])
            XCTAssertTrue(app.staticTexts["FLUX.3 Klein · Ligero"].waitForExistence(timeout: 5))
            attachWindow(window, named: "min-\(appearance)-modelos")
            let hub = app.buttons["browseHub"].firstMatch
            hub.click()
            let search = app.textFields["hubQuery"].firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            app.typeKey("a", modifierFlags: .command)
            search.typeText("Lykon/DreamShaper")
            XCTAssertEqual(search.value as? String, "Lykon/DreamShaper")
            let searchButton = app.buttons["Buscar"].firstMatch
            let canSearch = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == YES"), object: searchButton)
            if XCTWaiter.wait(for: [canSearch], timeout: 12) == .completed {
                app.typeKey(.return, modifierFlags: [])
            }
            attachWindow(window, named: "min-\(appearance)-hub")
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(search.waitForNonExistence(timeout: 5))
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(app.staticTexts["FLUX.3 Klein · Ligero"].waitForNonExistence(timeout: 5))

            app.typeKey("g", modifierFlags: [.command, .shift])
            XCTAssertTrue(app.staticTexts["Todavía no hay imágenes"].waitForExistence(timeout: 5))
            attachWindow(window, named: "min-\(appearance)-galeria-vacia")
            app.typeKey(.escape, modifierFlags: [])
            app.typeKey("n", modifierFlags: .command)
            let prompt = "Una figura geométrica en verde y arena."
            XCTAssertTrue(composer.waitForExistence(timeout: 5))
            typePrompt(prompt, into: composer)
            XCTAssertEqual(composer.value as? String, prompt)
            attachWindow(window, named: "min-\(appearance)-editor")
            app.typeKey(.return, modifierFlags: .command)
            XCTAssertTrue(app.buttons["Cancelar generación"].waitForExistence(timeout: 4))
            let sampling = app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier == %@ AND label == %@", "generationStatus", "Creando la imagen"))
                .firstMatch
            XCTAssertTrue(sampling.waitForExistence(timeout: 4))
            attachWindow(window, named: "min-\(appearance)-generando")
            let result = app.buttons["Ampliar imagen generada"].firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 15))
            attachWindow(window, named: "min-\(appearance)-resultado")
            XCTAssertTrue(result.isHittable)
            result.click()
            XCTAssertTrue(app.staticTexts["Vista previa"].waitForExistence(timeout: 5))
            attachWindow(window, named: "min-\(appearance)-visor")
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(app.staticTexts["Vista previa"].waitForNonExistence(timeout: 5))

            app.typeKey("g", modifierFlags: [.command, .shift])
            XCTAssertTrue(app.buttons[prompt].waitForExistence(timeout: 5))
            attachWindow(window, named: "min-\(appearance)-galeria")
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(app.staticTexts["Vista previa"].waitForExistence(timeout: 5))
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(app.staticTexts["Vista previa"].waitForNonExistence(timeout: 5))
            XCTAssertTrue(app.buttons[prompt].exists)
            app.typeKey(.escape, modifierFlags: [])
            app.typeKey(",", modifierFlags: .command)
            let settings = app.windows.containing(.staticText, identifier: "Memoria física").firstMatch
            XCTAssertTrue(settings.waitForExistence(timeout: 5))
            attachWindow(settings, named: "min-\(appearance)-ajustes")
            app.terminate()
        }
    }

    @MainActor func testGenerationOptionsShowEffectiveDimensionsAndPersist() {
        let app = XCUIApplication()
        app.launchEnvironment["IMAGESTUDIO_UI_TEST"] = UUID().uuidString
        app.launch()
        let options = app.buttons["generationOptions"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 10))
        options.click()
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Borrador")).firstMatch.click()
        app.popUpButtons["generationEdge"].click()
        app.menuItems["768 px"].click()
        app.popUpButtons["generationRatio"].click()
        app.menuItems["Panorámica · 16:9"].click()
        attachWindow(app, named: "Opciones de generación")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertEqual(options.value as? String, "Borrador, 768 × 432")
        app.terminate()
        app.launch()
        XCTAssertTrue(options.waitForExistence(timeout: 10))
        XCTAssertEqual(options.value as? String, "Borrador, 768 × 432")
    }

    @MainActor func testModelCatalogIsReachableBeforeDownloadingInBothAppearances() {
        let app = XCUIApplication()
        for appearance in ["light", "dark"] {
            app.launchEnvironment["IMAGESTUDIO_UI_TEST"] = UUID().uuidString
            app.launchEnvironment["IMAGESTUDIO_UI_APPEARANCE"] = appearance
            app.launch()
            XCTAssertTrue(app.staticTexts["Prepara el modelo local"].waitForExistence(timeout: 10))
            resizeToMinimum(app, window: app.windows.firstMatch)
            attachWindow(app, named: "Reverreal-\(appearance)-chat")
            app.buttons["Modelos"].firstMatch.click()
            XCTAssertTrue(app.staticTexts["FLUX.3 Klein · Equilibrado"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["FLUX.3 Klein · Ligero"].exists)
            XCTAssertTrue(app.buttons["Descargar FLUX.3 Klein · Ligero"].isEnabled)
            XCTAssertTrue(app.buttons["browseHub"].firstMatch.exists)
            attachWindow(app, named: "Reverreal-\(appearance)-modelos")
            app.buttons["Cerrar"].firstMatch.click()
            app.buttons["Galería"].firstMatch.click()
            XCTAssertTrue(app.staticTexts["Todavía no hay imágenes"].waitForExistence(timeout: 5))
            attachWindow(app, named: "Reverreal-\(appearance)-galeria")
            app.buttons["Cerrar"].firstMatch.click()
            app.typeKey(",", modifierFlags: .command)
            let settings = app.windows.containing(.staticText, identifier: "Memoria física").firstMatch
            XCTAssertTrue(settings.waitForExistence(timeout: 5))
            attachWindow(settings, named: "Reverreal-\(appearance)-ajustes")
            app.terminate()
        }
    }

    @MainActor func testOfflineOnboardingAndDraftAcrossRelaunch() {
        let app = XCUIApplication()
        app.launchEnvironment["IMAGESTUDIO_UI_TEST"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["Prepara el modelo local"].waitForExistence(timeout: 8))
        let composer = app.textViews["composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["generate"].isEnabled)
        focusComposer(app)
        typePrompt("Una taza azul", into: composer)
        XCTAssertEqual(composer.value as? String, "Una taza azul")
        app.terminate()
        app.launch()
        XCTAssertTrue(composer.waitForExistence(timeout: 8))
        XCTAssertEqual(composer.value as? String, "Una taza azul")
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        let blank = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in composer.value as? String != "Una taza azul" }, object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [blank], timeout: 5), .completed)
    }

    @MainActor func testRealGenerationThroughComposerAndRelaunch() throws {
        guard ProcessInfo.processInfo.environment["IMAGESTUDIO_REAL_UI"] == "1" else {
            throw XCTSkip("Set TEST_RUNNER_IMAGESTUDIO_REAL_UI=1 with a Klein server on loopback port 7859.")
        }
        let app = XCUIApplication()
        app.launchEnvironment["IMAGESTUDIO_UI_TEST"] = UUID().uuidString
        app.launchEnvironment["IMAGESTUDIO_UI_REAL_ENGINE"] = "1"
        app.launch()
        let composer = app.textViews["composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 12))
        let prompt = "Una taza amarilla de ceramica sobre una mesa gris con luz suave de la manana."
        focusComposer(app)
        typePrompt(prompt, into: composer)
        let entered = composer.value as? String
        XCTAssertEqual(entered, prompt)
        guard entered == prompt else { return }
        let send = app.buttons["generate"]
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == YES"), object: send)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 12), .completed)
        app.typeKey(.return, modifierFlags: .command)

        let result = app.buttons["Ampliar imagen generada"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 180))
        app.terminate()
        app.launch()
        XCTAssertTrue(result.waitForExistence(timeout: 12))
        attachWindow(app, named: "Resultado en el historial")
        result.click()
        XCTAssertTrue(app.buttons["Cerrar"].waitForExistence(timeout: 5))
        attachWindow(app, named: "Visor de imagen")
    }

    @MainActor private func typePrompt(_ prompt: String, into editor: XCUIElement) {
        for (index, word) in prompt.split(separator: " ").enumerated() {
            if index > 0 { editor.typeKey(.space, modifierFlags: []) }
            editor.typeText(String(word))
        }
    }

    @MainActor private func resizeToMinimum(_ app: XCUIApplication, window: XCUIElement) {
        app.activate()
        let bottomRight = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
            .withOffset(CGVector(dx: -4, dy: -4))
        let target = window.coordinate(withNormalizedOffset: CGVector(dx: 0.37, dy: 0.30))
        bottomRight.click(forDuration: 0.1, thenDragTo: target)
        XCTAssertEqual(window.frame.width, 690, accuracy: 3)
        // The XCTest window frame includes the title bar above SwiftUI's 460-point minimum.
        XCTAssertEqual(window.frame.height, 512, accuracy: 3)
    }

    @MainActor private func focusComposer(_ app: XCUIApplication) {
        app.activate()
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.69, dy: 0.96)).click()
    }

    @MainActor private func attachWindow(_ app: XCUIApplication, named name: String) {
        attachWindow(app.windows.firstMatch, named: name)
    }

    @MainActor private func attachWindow(_ window: XCUIElement, named name: String) {
        let app = XCUIApplication()
        if app.state != .runningForeground { app.activate() }
        let attachment = XCTAttachment(screenshot: window.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
