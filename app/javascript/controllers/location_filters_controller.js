import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["country", "city", "clearCountry", "clearCity"]
  static values = { countryCities: Object }

  connect() {
    this.syncCityOptions()
  }

  countryChanged() {
    this.syncCityOptions()
  }

  updateClearButtons() {
    if (this.hasClearCountryTarget) this.clearCountryTarget.hidden = !this.countryTarget.value
    if (this.hasClearCityTarget) this.clearCityTarget.hidden = !this.cityTarget.value
  }

  clearCountry() {
    this.countryTarget.value = ""
    this.cityTarget.value = ""
    this.syncCityOptions()
    this.submitLocation(this.countryTarget)
  }

  clearCity() {
    this.cityTarget.value = ""
    this.updateClearButtons()
    this.submitLocation(this.cityTarget)
  }

  submitLocation(field) {
    field.focus()
    field.form.requestSubmit()
  }

  syncCityOptions() {
    if (!this.hasCountryTarget || !this.hasCityTarget) return

    const selectedCountry = this.countryTarget.value || ""
    const selectedCity = this.cityTarget.value
    const cities = this.countryCitiesValue[selectedCountry] || []

    this.cityTarget.innerHTML = ""
    this.cityTarget.appendChild(this.buildOption("", this.cityTarget.dataset.placeholder || ""))

    cities.forEach((city) => {
      this.cityTarget.appendChild(this.buildOption(city, city))
    })

    if (cities.includes(selectedCity)) {
      this.cityTarget.value = selectedCity
    } else {
      this.cityTarget.value = ""
    }
    this.updateClearButtons()
  }

  buildOption(value, label) {
    const option = document.createElement("option")
    option.value = value
    option.textContent = label
    return option
  }
}
