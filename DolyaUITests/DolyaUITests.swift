import XCTest

@MainActor
final class DolyaUITests: XCTestCase {
    func testTwoCopiesCanBeSplitIndependently() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-reset"]
        app.launch()

        app.buttons["Новый чек"].tap()
        app.buttons["Продолжить"].tap()
        addParticipant("Анна", in: app)
        app.buttons["Добавить позицию"].tap()
        let name = app.textFields["Название"]
        name.tap()
        name.typeText("Пицца")
        app.steppers["Количество: 1"].buttons["Increment"].tap()
        let price = app.textFields["0,00"]
        price.tap()
        price.typeText("900")
        app.buttons["Сохранить"].tap()

        XCTAssertEqual(app.staticTexts.matching(identifier: "Пицца").count, 2)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "Забрать блюдо: Пицца")).count, 2)
        app.buttons["Настроить доли: Пицца"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Всего равных долей: 2"].waitForExistence(timeout: 5))
        app.buttons["Сохранить"].tap()

        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "Забрать блюдо: Пицца")).count, 1)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "Взять долю: Пицца")).count, 1)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "900,00")).firstMatch.exists)
        app.buttons["Забрать блюдо: Пицца"].tap()
        XCTAssertFalse(app.buttons["Забрать блюдо: Пицца"].exists)
        XCTAssertTrue(app.buttons["Вернуть блюдо: Пицца"].exists)
        XCTAssertTrue(app.buttons["Взять долю: Пицца"].exists)
    }

    func testPaymentCountrySetsCurrencyAndCardOption() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-reset"]
        app.launch()

        app.buttons["Мои способы перевода"].tap()
        app.buttons["Добавить способ"].tap()
        let country = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Страна")).firstMatch
        XCTAssertTrue(country.waitForExistence(timeout: 5))
        country.tap()
        app.buttons["Россия"].tap()
        XCTAssertTrue(app.staticTexts["RUB"].exists)
        app.buttons["Карта"].tap()
        let cardNumber = app.textFields["Номер карты"]
        XCTAssertTrue(cardNumber.exists)
        cardNumber.tap()
        cardNumber.typeText("4111111111111111")
        app.buttons["Сохранить"].tap()
        XCTAssertTrue(app.staticTexts["Карта · Россия"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Карта · RUB · Россия"].exists)
    }

    func testPassPhoneAndAssignRemaining() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-reset"]
        app.launch()

        app.buttons["Мои способы перевода"].tap()
        app.buttons["Добавить способ"].tap()
        let country = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Страна")).firstMatch
        country.tap()
        app.buttons["Россия"].tap()
        app.buttons["Карта"].tap()
        let cardNumber = app.textFields["Номер карты"]
        cardNumber.tap()
        cardNumber.typeText("4111111111111111")
        app.buttons["Сохранить"].tap()
        app.buttons["Добавить способ"].tap()
        country.tap()
        app.buttons["Россия"].tap()
        let phoneNumber = app.textFields["Номер телефона"]
        phoneNumber.tap()
        phoneNumber.typeText("77001112233")
        app.buttons["Сохранить"].tap()
        app.buttons["Готово"].tap()
        let paymentScreenClosed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: app.navigationBars["Способы перевода"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [paymentScreenClosed], timeout: 5), .completed)

        app.buttons["Новый чек"].tap()
        app.buttons["Продолжить"].tap()
        XCTAssertTrue(app.staticTexts["Позиции"].waitForExistence(timeout: 5))
        let currencyButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Валюта чека")).firstMatch
        XCTAssertTrue(currencyButton.exists)
        let otherCurrency = currencyButton.label.contains("RUB") ? "KZT" : "RUB"
        currencyButton.tap()
        let currencyRow = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", otherCurrency)).firstMatch
        XCTAssertTrue(currencyRow.waitForExistence(timeout: 5))
        currencyRow.tap()
        XCTAssertTrue(app.buttons["Валюта чека: \(otherCurrency)"].waitForExistence(timeout: 5))

        addParticipant("Анна", in: app)
        addParticipant("Борис", in: app)

        app.buttons["Добавить позицию"].tap()
        let name = app.textFields["Название"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Пицца")
        let price = app.textFields["0,00"]
        price.tap()
        price.typeText("900")
        app.buttons["Сохранить"].tap()

        app.buttons["Исправить: Пицца"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(" Маргарита")
        app.buttons["Очистить стоимость"].tap()
        price.tap()
        price.typeText("750")
        app.buttons["Сохранить"].tap()
        XCTAssertTrue(app.buttons["Исправить: Пицца Маргарита"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "750,00"))
            .firstMatch.exists)

        keepScreenshot("Чек с позицией", app: app)

        app.buttons["Передать: Борис"].tap()
        app.buttons["Забрать всё оставшееся"].tap()
        XCTAssertTrue(app.staticTexts["Все позиции распределены"].exists)
        XCTAssertFalse(app.buttons["Анна"].exists)
        XCTAssertFalse(app.buttons["Вернуть порцию: Пицца Маргарита"].exists)
        XCTAssertFalse(app.buttons["Настроить доли: Пицца Маргарита"].exists)
        XCTAssertTrue(app.buttons["Изменить распределение"].exists)
        app.buttons["Исправить: Пицца Маргарита"].tap()
        XCTAssertTrue(app.staticTexts["Сейчас: по штукам"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["По долям"].exists)
        app.buttons["Изменить доли и порции"].tap()
        XCTAssertTrue(app.staticTexts["Распределение"].waitForExistence(timeout: 5))
        app.buttons["Разделить на доли"].tap()
        app.buttons["Сменить способ и распределить заново"].tap()
        XCTAssertTrue(app.staticTexts["Проверьте позиции: 1"].exists)
        app.buttons["Сбросить правки"].tap()
        app.buttons["Сохранить распределение"].tap()
        app.buttons["Посмотреть итоги"].tap()
        XCTAssertTrue(app.staticTexts["Итоги"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Расчёт готов"].exists)
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "750,00"))
            .firstMatch.exists)
        keepScreenshot("Итоги расчёта", app: app)
        app.buttons["Отправить расчёт"].tap()
        XCTAssertTrue(app.staticTexts["Перед отправкой"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Реквизиты для всех"].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Кто оплатил")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "4111111111111111")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "77001112233")).firstMatch.exists)
        let sharedText = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "4111111111111111")).firstMatch.label
        let borisAmounts = sharedText.components(separatedBy: "\n").filter { $0.hasPrefix("Борис:") }
        XCTAssertFalse(borisAmounts.isEmpty)
        XCTAssertEqual(Set(borisAmounts).count, borisAmounts.count)
        XCTAssertTrue(app.buttons["Отправить суммы и реквизиты"].exists)
        keepScreenshot("Перед отправкой", app: app)
    }

    private func addParticipant(_ name: String, in app: XCUIApplication) {
        app.buttons["Добавить"].tap()
        let field = app.textFields["Имя участника"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        app.buttons["Сохранить"].tap()
    }

    private func keepScreenshot(_ name: String, app: XCUIApplication) {
        XCTContext.runActivity(named: name) { activity in
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.lifetime = .keepAlways
            activity.add(attachment)
        }
    }
}
