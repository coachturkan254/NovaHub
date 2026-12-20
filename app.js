
import { supabase } from "./supabase.js";

// Form elements
const form = document.getElementById("auth-form");
const nameField = document.getElementById("name-field");
const usernameInput = document.getElementById("full-name");
const emailInput = document.getElementById("email");
const passwordInput = document.getElementById("password");
const message = document.getElementById("message");
const submitButton = document.getElementById("submit-button");

const heading = document.getElementById("heading");
const subtitle = document.getElementById("subtitle");
const switchLabel = document.getElementById("switch-label");
const switchButton = document.getElementById("switch-mode");

let isSignUp = false;

// Display messages
function showMessage(text, type = "") {
  message.textContent = text;
  message.className = type;
}

// Switch between login and registration
switchButton.addEventListener("click", () => {
  isSignUp = !isSignUp;

  showMessage("");

  if (isSignUp) {
    heading.textContent = "Create your account.";
    subtitle.textContent =
      "Join NovaHub and start exploring new opportunities.";

    nameField.classList.remove("hidden");
    usernameInput.required = true;

    submitButton.textContent = "Create account";
    switchLabel.textContent = "Already have an account?";
    switchButton.textContent = "Sign in";
  } else {
    heading.textContent = "Welcome back.";
    subtitle.textContent =
      "Sign in and continue your journey with NovaHub.";

    nameField.classList.add("hidden");
    usernameInput.required = false;

    submitButton.textContent = "Sign in";
    switchLabel.textContent = "New to NovaHub?";
    switchButton.textContent = "Create account";
  }
});

// Handle registration and login
form.addEventListener("submit", async (event) => {
  event.preventDefault();

  const email = emailInput.value.trim();
  const password = passwordInput.value;
  const username = usernameInput.value.trim();

  showMessage("");

  if (!email || !password) {
    showMessage("Please enter your email and password.", "error");
    return;
  }

  if (isSignUp && !username) {
    showMessage("Please choose a username.", "error");
    return;
  }

  if (password.length < 6) {
    showMessage("Your password must contain at least 6 characters.", "error");
    return;
  }

  submitButton.disabled = true;
  submitButton.textContent = isSignUp
    ? "Creating account..."
    : "Signing in...";

  try {
    if (isSignUp) {
      const { data, error } = await supabase.auth.signUp({
        email,
        password,
        options: {
          data: {
            username: username
          }
        }
      });

      if (error) throw error;

      if (data.session) {
        showMessage(
          "Your NovaHub account has been created successfully!",
          "success"
        );
      } else {
        showMessage(
          "Account created! Please check your email for a confirmation link before signing in.",
          "success"
        );
      }
    } else {
      const { data, error } =
        await supabase.auth.signInWithPassword({
          email,
          password
        });

      if (error) throw error;

      if (data.session) {
        showMessage(
          "Welcome back! You are now signed in to NovaHub.",
          "success"
        );
      }
    }
  } catch (error) {
    showMessage(
      error.message || "Something went wrong. Please try again.",
      "error"
    );
  } finally {
    submitButton.disabled = false;
    submitButton.textContent = isSignUp
      ? "Create account"
      : "Sign in";
  }
});
